//! Проверка подписи релиза средствами Windows (CNG): ECDSA P-256, SHA-256, подпись — 64 байта r‖s.

use std::ptr::{null, null_mut};

use sha2::{Digest, Sha256};
use windows_sys::Win32::Security::Cryptography::{
    BCryptCloseAlgorithmProvider, BCryptDestroyKey, BCryptImportKeyPair, BCryptOpenAlgorithmProvider, BCryptVerifySignature,
    BCRYPT_ALG_HANDLE, BCRYPT_ECCPUBLIC_BLOB, BCRYPT_ECDSA_P256_ALGORITHM, BCRYPT_ECDSA_PUBLIC_P256_MAGIC, BCRYPT_KEY_HANDLE,
};

/// Подписано ли [data] ключом с точкой [point] (X и Y подряд).
pub fn verify(point: &[u8; 64], data: &[u8], signature: &[u8]) -> bool {
    if signature.len() != 64 {
        return false;
    }
    let hash = Sha256::digest(data);
    // BCRYPT_ECCKEY_BLOB: метка, длина координаты и сами координаты
    let mut blob = Vec::with_capacity(8 + 64);
    blob.extend_from_slice(&BCRYPT_ECDSA_PUBLIC_P256_MAGIC.to_le_bytes());
    blob.extend_from_slice(&32u32.to_le_bytes());
    blob.extend_from_slice(point);
    unsafe {
        let mut algorithm: BCRYPT_ALG_HANDLE = null_mut();
        if BCryptOpenAlgorithmProvider(&mut algorithm, BCRYPT_ECDSA_P256_ALGORITHM, null(), 0) != 0 {
            return false;
        }
        let mut key: BCRYPT_KEY_HANDLE = null_mut();
        let ok = BCryptImportKeyPair(algorithm, null_mut(), BCRYPT_ECCPUBLIC_BLOB, &mut key, blob.as_ptr(), blob.len() as u32, 0) == 0
            && BCryptVerifySignature(key, null(), hash.as_ptr(), hash.len() as u32, signature.as_ptr(), signature.len() as u32, 0) == 0;
        if !key.is_null() {
            BCryptDestroyKey(key);
        }
        BCryptCloseAlgorithmProvider(algorithm, 0);
        ok
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::manifest::{base64, public_point};

    // Подписано пробным ключом тем же способом, что и релизы (scripts/sign-release.mjs)
    const KEY: &str = "-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE64Wm5kKa5bS4yRrisZ4xDP6TU0I5\n/iNVaVa1mZnIMosGLWV+1Zksw0meMLHnFQYLMpl8BderCalojEaRGVrdgA==\n-----END PUBLIC KEY-----\n";
    const MANIFEST: &str = r#"{"product":"electron-desktop","version":"9.9.9","channel":"stable","files":{"win32":{"name":"a.exe","size":5,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}"#;
    const SIGNATURE: &str = "PZS18+x+xlaewawQFMUOf4pXl9KjHlFv6lg2v734A8vZeb7s56yRgpxbhO2L6/BLznhkZcuRQNvXmVFDsN23JA==";

    #[test]
    fn signature_is_checked() {
        let point = public_point(KEY).unwrap();
        let signature = base64(SIGNATURE).unwrap();
        assert!(verify(&point, MANIFEST.as_bytes(), &signature));
        assert!(!verify(&point, MANIFEST.replace("9.9.9", "9.9.8").as_bytes(), &signature));
        let mut spoiled = signature.clone();
        spoiled[5] ^= 1;
        assert!(!verify(&point, MANIFEST.as_bytes(), &spoiled));
        assert!(!verify(&point, MANIFEST.as_bytes(), &signature[..63]));
        // чужим ключом (тем, что вшит в службу) пробная подпись не проходит
        assert!(!verify(&public_point(crate::manifest::PUBLIC_KEY).unwrap(), MANIFEST.as_bytes(), &signature));
    }
}
