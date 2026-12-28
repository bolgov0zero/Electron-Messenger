//! Выбор релиза из ответа GitHub. Без вызовов Windows, чтобы проверяться тестами на любой системе.

use serde_json::Value;

pub struct Release {
    pub version: String,
    pub url: String,
    pub sha256: String,
}

pub fn parse_version(v: &str) -> Vec<u64> {
    v.trim_start_matches(|c: char| c.is_ascii_alphabetic())
        .split('.')
        .map(|p| p.parse().unwrap_or(0))
        .collect()
}

/// Релиз с установщиком для Windows из репозитория `repo`; без контрольной суммы не берём
pub fn parse(data: &Value, repo: &str) -> Result<Release, String> {
    let version = data["tag_name"].as_str().ok_or("в релизе нет версии")?;
    let version = version.trim_start_matches(|c: char| c.is_ascii_alphabetic()).to_string();
    let asset = data["assets"]
        .as_array()
        .and_then(|a| a.iter().find(|a| a["name"].as_str().is_some_and(|n| n.to_lowercase().ends_with(".exe"))))
        .ok_or("в релизе нет установщика для Windows")?;
    let url = asset["browser_download_url"].as_str().unwrap_or_default().to_string();
    if !url.starts_with(&format!("https://github.com/{repo}/releases/download/")) {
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

/// Канал беты: самый новый из стабильных и бета-релизов (pre-release с тегом b<число>), черновики не в счёт.
/// То же правило, что у клиента (client-flutter/lib/core/update.dart, newestRelease).
pub fn newest(list: &Value, repo: &str) -> Result<Release, String> {
    let is_beta_tag = |tag: &str| tag.strip_prefix('b').is_some_and(|rest| rest.starts_with(|c: char| c.is_ascii_digit()));
    list.as_array()
        .ok_or("непонятный ответ GitHub")?
        .iter()
        .filter(|r| r["draft"].as_bool() != Some(true))
        .filter(|r| r["prerelease"].as_bool() != Some(true) || r["tag_name"].as_str().is_some_and(is_beta_tag))
        .filter_map(|r| parse(r, repo).ok())
        .max_by_key(|r| parse_version(&r.version))
        .ok_or_else(|| "подходящих релизов нет".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const REPO: &str = "o/r";

    fn release(tag: &str, prerelease: bool, draft: bool) -> Value {
        json!({ "tag_name": tag, "prerelease": prerelease, "draft": draft, "assets": [{
            "name": "Setup.exe",
            "browser_download_url": format!("https://github.com/{REPO}/releases/download/{tag}/Setup.exe"),
            "digest": format!("sha256:{}", "a".repeat(64)),
        }] })
    }

    #[test]
    fn beta_takes_newest_and_skips_drafts_and_foreign_prereleases() {
        let list = json!([
            release("b3.99.1", true, false),
            release("b5.0.0", true, true),
            release("native-beta", true, false),
            release("nightly-9.0.0", true, false),
            release("b3.99.10", true, false),
            release("c3.43.0", false, false),
        ]);
        assert_eq!(newest(&list, REPO).unwrap().version, "3.99.10");
    }

    #[test]
    fn stable_release_reaches_beta() {
        let list = json!([release("b3.99.1", true, false), release("c4.0.0", false, false)]);
        assert_eq!(newest(&list, REPO).unwrap().version, "4.0.0");
    }

    #[test]
    fn foreign_address_and_missing_digest_are_refused() {
        let mut other = release("c4.0.0", false, false);
        other["assets"][0]["browser_download_url"] = json!("https://example.com/Setup.exe");
        assert!(parse(&other, REPO).is_err());
        let mut bare = release("c4.0.0", false, false);
        bare["assets"][0]["digest"] = Value::Null;
        assert!(parse(&bare, REPO).is_err());
        assert!(newest(&json!([other, bare]), REPO).is_err());
    }
}
