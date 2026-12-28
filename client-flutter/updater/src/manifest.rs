//! Релиз, принесённый приложением: подписанное описание (update.json), подпись и установщик.
//! Без вызовов Windows, чтобы проверяться тестами на любой системе; саму подпись проверяет verify.rs.

use serde_json::Value;

/// Открытый ключ подписи релизов — тот же, что scripts/update-key.pub (это проверяет тест приложения).
pub const PUBLIC_KEY: &str = include_str!("update-key.pub");

pub const MAX_TEXT: u64 = 64 * 1024;
pub const MAX_SETUP: u64 = 500 * 1024 * 1024;

pub struct Signed {
    pub version: String,
    pub size: u64,
    pub sha256: String,
}

/// Что в подписанном описании сказано про установщик Windows. Вызывать только после проверки подписи.
pub fn parse(manifest: &[u8]) -> Result<Signed, String> {
    let data: Value = serde_json::from_slice(manifest).map_err(|_| "описание релиза испорчено")?;
    if data["product"].as_str() != Some("electron-desktop") {
        return Err("описание релиза от другой программы".into());
    }
    let version = data["version"].as_str().unwrap_or_default();
    let numbers = version.split('.').collect::<Vec<_>>();
    if numbers.len() != 3 || !numbers.iter().all(|n| !n.is_empty() && n.len() < 9 && n.bytes().all(|b| b.is_ascii_digit())) {
        return Err("в описании релиза нет версии".into());
    }
    let file = &data["files"]["win32"];
    let size = file["size"].as_u64().filter(|s| *s > 0 && *s <= MAX_SETUP).ok_or("в релизе нет установщика для Windows")?;
    let sha256 = file["sha256"]
        .as_str()
        .filter(|d| d.len() == 64 && d.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)))
        .ok_or("у релиза нет контрольной суммы")?
        .to_string();
    Ok(Signed { version: version.to_string(), size, sha256 })
}

pub fn base64(text: &str) -> Option<Vec<u8>> {
    let text = text.trim().trim_end_matches('=');
    let mut out = Vec::with_capacity(text.len() * 3 / 4);
    let (mut acc, mut bits) = (0u32, 0);
    for c in text.bytes().filter(|c| !c.is_ascii_whitespace()) {
        let v = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            _ => return None,
        };
        acc = (acc << 6) | u32::from(v);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((acc >> bits) as u8);
        }
    }
    Some(out)
}

/// Точка открытого ключа P-256 (X и Y подряд) из PEM: в SPKI это последние 64 байта после метки 04.
pub fn public_point(pem: &str) -> Option<[u8; 64]> {
    let body: String = pem.lines().filter(|l| !l.starts_with("-----")).collect();
    let der = base64(&body)?;
    let tail = der.len().checked_sub(65)?;
    if der.len() != 91 || der[tail] != 4 {
        return None;
    }
    der[tail + 1..].try_into().ok()
}

/// Папку называет обычный пользователь, а читает её служба с правами системы: только диски этого компьютера.
/// Сетевой путь заставил бы систему представиться чужому серверу.
pub fn local_path(path: &str) -> bool {
    let b = path.as_bytes();
    b.len() >= 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && (b[2] == b'\\' || b[2] == b'/')
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn manifest(version: &str, product: &str) -> Vec<u8> {
        json!({ "product": product, "version": version, "files": { "win32": { "size": 5, "sha256": "a".repeat(64) } } })
            .to_string()
            .into_bytes()
    }

    #[test]
    fn signed_description_is_read() {
        let signed = parse(&manifest("4.3.0", "electron-desktop")).unwrap();
        assert_eq!((signed.version.as_str(), signed.size), ("4.3.0", 5));
        assert!(parse(&manifest("4.3.0", "other")).is_err());
        assert!(parse(&manifest("4.3", "electron-desktop")).is_err());
        assert!(parse(&manifest("4.3.x", "electron-desktop")).is_err());
        assert!(parse(b"{").is_err());
    }

    #[test]
    fn built_in_key_is_p256() {
        assert!(public_point(PUBLIC_KEY).is_some());
        assert!(public_point("-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----").is_none());
        assert_eq!(base64("aGVsbG8=").unwrap(), b"hello");
        assert!(base64("a*").is_none());
    }

    #[test]
    fn only_local_folders_are_read() {
        assert!(local_path(r"C:\Users\anna\AppData\Local\Temp\electron-update-1"));
        for bad in [r"\\host\share", r"\\?\UNC\host\share", "//host/share", r"\\.\pipe\x", "temp", ""] {
            assert!(!local_path(bad), "{bad}");
        }
    }
}
