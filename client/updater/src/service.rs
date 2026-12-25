use std::ffi::OsString;
use std::fs;
use std::io::{Read, Write};
use std::os::windows::ffi::{OsStrExt, OsStringExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::ptr::{null, null_mut};
use std::thread::sleep;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use sha2::{Digest, Sha256};
use windows_service::service::{
    ServiceControl, ServiceControlAccept, ServiceExitCode, ServiceState, ServiceStatus, ServiceType,
};
use windows_service::service_control_handler::{self, ServiceControlHandlerResult};
use windows_service::{define_windows_service, service_dispatcher};
use windows_sys::Win32::Foundation::{CloseHandle, HANDLE, INVALID_HANDLE_VALUE};
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Environment::{CreateEnvironmentBlock, DestroyEnvironmentBlock};
use windows_sys::Win32::System::RemoteDesktop::{ProcessIdToSessionId, WTSQueryUserToken};
use windows_sys::Win32::System::Threading::{
    CreateProcessAsUserW, OpenProcess, QueryFullProcessImageNameW, TerminateProcess, WaitForSingleObject,
    CREATE_UNICODE_ENVIRONMENT, PROCESS_INFORMATION, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_TERMINATE,
    STARTUPINFOW,
};

const SERVICE_NAME: &str = "ElectronUpdater";
const REPO: &str = "bolgov0zero/Electron-Messenger";
const APP_EXE: &str = "Electron.exe";
const USER_AGENT: &str = "Electron-Updater";
/// Право дождаться завершения процесса (SYNCHRONIZE)
const SYNCHRONIZE: u32 = 0x0010_0000;

type Result<T> = std::result::Result<T, String>;

define_windows_service!(ffi_service_main, service_main);

pub fn run() {
    let _ = service_dispatcher::start(SERVICE_NAME, ffi_service_main);
}

// Аргументы запуска намеренно не читаются: их может задать любой, кому разрешено запускать службу
fn service_main(_args: Vec<OsString>) {
    let handler = |control| match control {
        ServiceControl::Interrogate => ServiceControlHandlerResult::NoError,
        _ => ServiceControlHandlerResult::NotImplemented,
    };
    let Ok(handle) = service_control_handler::register(SERVICE_NAME, handler) else { return };
    let report = |state: ServiceState| {
        let _ = handle.set_service_status(ServiceStatus {
            service_type: ServiceType::OWN_PROCESS,
            current_state: state,
            controls_accepted: ServiceControlAccept::empty(),
            exit_code: ServiceExitCode::Win32(0),
            checkpoint: 0,
            wait_hint: Duration::default(),
            process_id: None,
        });
    };
    report(ServiceState::Running);
    if let Some(dir) = std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf)) {
        let status = Status::new(&dir);
        status.write("checking", 0, "", "");
        if let Err(e) = update(&dir, &status) {
            log(&dir, &format!("ошибка: {e}"));
            status.write("error", 0, "", &e);
        }
    }
    report(ServiceState::Stopped);
}

/// Ход обновления: клиент читает этот файл (пользователям он доступен только на чтение)
struct Status {
    file: PathBuf,
    run: u64,
}

impl Status {
    fn new(dir: &Path) -> Self {
        let run = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0);
        Status { file: dir.join("status.json"), run }
    }

    fn write(&self, state: &str, percent: u64, version: &str, error: &str) {
        let body = serde_json::json!({
            "run": self.run, "state": state, "percent": percent, "version": version, "error": error
        })
        .to_string();
        let tmp = self.file.with_extension("tmp");
        if fs::write(&tmp, body).is_err() {
            return;
        }
        // Замена не проходит, пока клиент читает прежний файл
        for _ in 0..20 {
            if fs::rename(&tmp, &self.file).is_ok() {
                return;
            }
            sleep(Duration::from_millis(50));
        }
    }
}

fn log(dir: &Path, line: &str) {
    let file = dir.join("updater.log");
    if fs::metadata(&file).map(|m| m.len() > 256 * 1024).unwrap_or(false) {
        let _ = fs::remove_file(&file);
    }
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&file) {
        let secs = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let _ = writeln!(f, "{secs} {line}");
    }
}

/// Файлы, которые пишет установщик: UTF-16 с меткой порядка байт или обычный текст
fn read_text(file: &Path) -> Result<String> {
    let bytes = fs::read(file).map_err(|e| format!("не читается {}: {e}", file.display()))?;
    let text = match bytes.strip_prefix(&[0xFF, 0xFE]) {
        Some(rest) => {
            let units: Vec<u16> = rest.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
            String::from_utf16_lossy(&units)
        }
        None => String::from_utf8_lossy(&bytes).into_owned(),
    };
    Ok(text.trim().trim_end_matches('\0').to_string())
}

fn parse_version(v: &str) -> Vec<u64> {
    v.trim_start_matches(|c: char| c.is_ascii_alphabetic())
        .split('.')
        .map(|p| p.parse().unwrap_or(0))
        .collect()
}

/// Клиент, установленный вне Program Files, обычный пользователь мог бы подменить
fn in_program_files(dir: &str) -> bool {
    let dir = dir.to_lowercase();
    ["ProgramW6432", "ProgramFiles", "ProgramFiles(x86)"]
        .iter()
        .filter_map(|v| std::env::var(v).ok())
        .any(|root| dir.starts_with(&format!("{}\\", root.to_lowercase())))
}

fn agent() -> ureq::Agent {
    use ureq::tls::{RootCerts, TlsConfig, TlsProvider};
    ureq::Agent::config_builder()
        .timeout_connect(Some(Duration::from_secs(30)))
        .timeout_global(Some(Duration::from_secs(20 * 60)))
        .tls_config(
            TlsConfig::builder()
                .provider(TlsProvider::NativeTls)
                // Хранилище сертификатов Windows: иначе не пройдёт проверяющий трафик корпоративный прокси
                .root_certs(RootCerts::PlatformVerifier)
                .build(),
        )
        .build()
        .into()
}

struct Release {
    version: String,
    url: String,
    sha256: String,
}

fn latest_release(agent: &ureq::Agent) -> Result<Release> {
    let body = agent
        .get(format!("https://api.github.com/repos/{REPO}/releases/latest"))
        .header("User-Agent", USER_AGENT)
        .call()
        .map_err(|e| format!("GitHub не отвечает: {e}"))?
        .body_mut()
        .read_to_string()
        .map_err(|e| format!("ответ GitHub не прочитан: {e}"))?;
    let data: serde_json::Value = serde_json::from_str(&body).map_err(|e| format!("непонятный ответ GitHub: {e}"))?;
    let version = data["tag_name"].as_str().ok_or("в релизе нет версии")?;
    let version = version.trim_start_matches(|c: char| c.is_ascii_alphabetic()).to_string();
    let asset = data["assets"]
        .as_array()
        .and_then(|a| a.iter().find(|a| a["name"].as_str().is_some_and(|n| n.to_lowercase().ends_with(".exe"))))
        .ok_or("в релизе нет установщика для Windows")?;
    let url = asset["browser_download_url"].as_str().unwrap_or_default().to_string();
    if !url.starts_with(&format!("https://github.com/{REPO}/releases/download/")) {
        return Err("недоверенный адрес установщика".into());
    }
    let sha256 = asset["digest"]
        .as_str()
        .and_then(|d| d.strip_prefix("sha256:"))
        .filter(|d| d.len() == 64)
        .ok_or("у релиза нет контрольной суммы")?
        .to_lowercase();
    Ok(Release { version, url, sha256 })
}

fn download(agent: &ureq::Agent, release: &Release, dest: &Path, status: &Status) -> Result<()> {
    let mut response = agent
        .get(&release.url)
        .header("User-Agent", USER_AGENT)
        .call()
        .map_err(|e| format!("установщик не скачивается: {e}"))?;
    let total: u64 = response
        .headers()
        .get("content-length")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse().ok())
        .unwrap_or(0);
    let mut reader = response.body_mut().as_reader();
    let mut file = fs::File::create(dest).map_err(|e| format!("не создаётся файл установщика: {e}"))?;
    let mut hash = Sha256::new();
    let mut buf = vec![0u8; 64 * 1024];
    let (mut received, mut shown) = (0u64, 0u64);
    loop {
        let n = reader.read(&mut buf).map_err(|e| format!("загрузка прервалась: {e}"))?;
        if n == 0 {
            break;
        }
        file.write_all(&buf[..n]).map_err(|e| format!("установщик не записывается: {e}"))?;
        hash.update(&buf[..n]);
        received += n as u64;
        if total > 0 {
            let percent = received * 100 / total;
            if percent != shown {
                shown = percent;
                status.write("downloading", percent, &release.version, "");
            }
        }
    }
    drop(file);
    let actual: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if actual != release.sha256 {
        let _ = fs::remove_file(dest);
        return Err("контрольная сумма установщика не совпала".into());
    }
    Ok(())
}

fn update(dir: &Path, status: &Status) -> Result<()> {
    let installed = read_text(&dir.join("version.txt"))?;
    let app_dir = read_text(&dir.join("app-dir.txt"))?;
    if !in_program_files(&app_dir) {
        return Err("клиент установлен не в Program Files".into());
    }
    let agent = agent();
    let release = latest_release(&agent)?;
    if parse_version(&release.version) <= parse_version(&installed) {
        status.write("uptodate", 0, &installed, "");
        return Ok(());
    }
    log(dir, &format!("обновление {installed} -> {}", release.version));
    let setup = dir.join("setup.exe");
    status.write("downloading", 0, &release.version, "");
    download(&agent, &release, &setup, status)?;

    status.write("installing", 100, &release.version, "");
    // Клиент успевает увидеть это состояние и сообщить серверу о перезапуске
    sleep(Duration::from_secs(3));
    let exe = Path::new(&app_dir).join(APP_EXE);
    let sessions = stop_app(&exe);

    let tmp = dir.join("tmp");
    let _ = fs::create_dir_all(&tmp);
    let result = Command::new(&setup)
        .args(["/S", "/allusers", "--updater-service"])
        // Временные файлы установщика — в защищённой папке, а не в общей C:\Windows\Temp
        .env("TEMP", &tmp)
        .env("TMP", &tmp)
        .status();

    // Клиент возвращается в те сеансы, где был открыт, и при неудачной установке тоже
    for session in sessions {
        if let Err(e) = start_in_session(session, &exe) {
            log(dir, &format!("клиент не запущен в сеансе {session}: {e}"));
        }
    }
    let _ = fs::remove_file(&setup);
    match result {
        Ok(code) if code.success() => {
            log(dir, "установлено");
            status.write("done", 100, &release.version, "");
            Ok(())
        }
        Ok(code) => Err(format!("установщик завершился с кодом {}", code.code().unwrap_or(-1))),
        Err(e) => Err(format!("установщик не запустился: {e}")),
    }
}

fn wide(s: impl AsRef<std::ffi::OsStr>) -> Vec<u16> {
    s.as_ref().encode_wide().chain(Some(0)).collect()
}

fn from_wide(buf: &[u16]) -> OsString {
    let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    OsString::from_wide(&buf[..len])
}

/// PID процессов с именем клиента
fn processes_named(name: &str) -> Vec<u32> {
    let mut found = Vec::new();
    unsafe {
        let snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if snapshot == INVALID_HANDLE_VALUE {
            return found;
        }
        let mut entry: PROCESSENTRY32W = std::mem::zeroed();
        entry.dwSize = std::mem::size_of::<PROCESSENTRY32W>() as u32;
        let mut ok = Process32FirstW(snapshot, &mut entry);
        while ok != 0 {
            if from_wide(&entry.szExeFile).to_string_lossy().eq_ignore_ascii_case(name) {
                found.push(entry.th32ProcessID);
            }
            ok = Process32NextW(snapshot, &mut entry);
        }
        CloseHandle(snapshot);
    }
    found
}

/// Закрывает клиент у всех вошедших пользователей и возвращает сеансы, где он был открыт.
/// Установщик сам этого сделать не может: от имени системы он видит только процессы системы.
fn stop_app(exe: &Path) -> Vec<u32> {
    let target = exe.to_string_lossy().to_lowercase();
    let mut sessions = Vec::new();
    for _ in 0..3 {
        for pid in processes_named(APP_EXE) {
            unsafe {
                let process =
                    OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE, 0, pid);
                if process.is_null() {
                    continue;
                }
                let mut path = [0u16; 1024];
                let mut len = path.len() as u32;
                if QueryFullProcessImageNameW(process, 0, path.as_mut_ptr(), &mut len) != 0
                    && from_wide(&path).to_string_lossy().to_lowercase() == target
                {
                    let mut session = 0;
                    if ProcessIdToSessionId(pid, &mut session) != 0 && session != 0 && !sessions.contains(&session) {
                        sessions.push(session);
                    }
                    TerminateProcess(process, 0);
                    WaitForSingleObject(process, 5000);
                }
                CloseHandle(process);
            }
        }
        sleep(Duration::from_millis(500));
    }
    sessions
}

/// Запускает клиент в сеансе пользователя с его обычными (не повышенными) правами
fn start_in_session(session: u32, exe: &Path) -> Result<()> {
    let last = || std::io::Error::last_os_error().to_string();
    unsafe {
        let mut token: HANDLE = null_mut();
        if WTSQueryUserToken(session, &mut token) == 0 {
            return Err(last());
        }
        let mut environment = null_mut();
        if CreateEnvironmentBlock(&mut environment, token, 0) == 0 {
            let e = last();
            CloseHandle(token);
            return Err(e);
        }
        let application = wide(exe);
        let mut command = wide(format!("\"{}\" --after-update", exe.display()));
        let folder = wide(exe.parent().unwrap_or(exe));
        let mut desktop = wide("winsta0\\default");
        let mut startup: STARTUPINFOW = std::mem::zeroed();
        startup.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
        startup.lpDesktop = desktop.as_mut_ptr();
        let mut info: PROCESS_INFORMATION = std::mem::zeroed();
        let ok = CreateProcessAsUserW(
            token,
            application.as_ptr(),
            command.as_mut_ptr(),
            null(),
            null(),
            0,
            CREATE_UNICODE_ENVIRONMENT,
            environment,
            folder.as_ptr(),
            &startup,
            &mut info,
        );
        let error = if ok == 0 { Some(last()) } else { None };
        if ok != 0 {
            CloseHandle(info.hProcess);
            CloseHandle(info.hThread);
        }
        DestroyEnvironmentBlock(environment);
        CloseHandle(token);
        match error {
            Some(e) => Err(e),
            None => Ok(()),
        }
    }
}
