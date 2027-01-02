use crate::models::claudebar_dir;
use base64::{engine::general_purpose, Engine as _};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

pub fn agy_cli_dir() -> PathBuf {
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".gemini")
        .join("antigravity-cli")
}

pub fn agy_token_file_path() -> PathBuf {
    agy_cli_dir().join("antigravity-oauth-token")
}

pub fn vault_dir() -> PathBuf {
    claudebar_dir().join("antigravity-vault")
}

fn email_hash(email: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(email.trim().to_lowercase().as_bytes());
    let digest = hasher.finalize();
    let mut out = String::with_capacity(32);
    for b in &digest[..16] {
        out.push_str(&format!("{b:02x}"));
    }
    out
}

fn vault_index_path() -> PathBuf {
    vault_dir().join("index.json")
}

fn load_index() -> HashMap<String, String> {
    let Ok(bytes) = fs::read(vault_index_path()) else {
        return HashMap::new();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

fn save_index(map: &HashMap<String, String>) -> Result<(), String> {
    fs::create_dir_all(vault_dir()).map_err(|e| format!("无法创建保险箱目录: {e}"))?;
    let bytes = serde_json::to_vec_pretty(map).map_err(|e| format!("编码索引失败: {e}"))?;
    fs::write(vault_index_path(), bytes).map_err(|e| format!("写入索引失败: {e}"))
}

#[cfg(windows)]
fn dpapi_encrypt(plaintext: &[u8]) -> Result<Vec<u8>, String> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    let input = CRYPT_INTEGER_BLOB {
        cbData: plaintext.len() as u32,
        pbData: plaintext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: std::ptr::null_mut(),
    };
    let ok = unsafe {
        CryptProtectData(
            &input,
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err("Windows DPAPI 加密失败".to_string());
    }
    let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
    let encrypted = slice.to_vec();
    unsafe {
        LocalFree(output.pbData as _);
    }
    Ok(encrypted)
}

#[cfg(windows)]
fn dpapi_decrypt(ciphertext: &[u8]) -> Result<Vec<u8>, String> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    let input = CRYPT_INTEGER_BLOB {
        cbData: ciphertext.len() as u32,
        pbData: ciphertext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: std::ptr::null_mut(),
    };
    let ok = unsafe {
        CryptUnprotectData(
            &input,
            std::ptr::null_mut(),
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err("Windows DPAPI 解密失败（仅当前 Windows 用户可解）".to_string());
    }
    let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
    let decrypted = slice.to_vec();
    unsafe {
        LocalFree(output.pbData as _);
    }
    Ok(decrypted)
}

#[cfg(not(windows))]
fn dpapi_encrypt(plaintext: &[u8]) -> Result<Vec<u8>, String> {
    Ok(plaintext.to_vec())
}

#[cfg(not(windows))]
fn dpapi_decrypt(ciphertext: &[u8]) -> Result<Vec<u8>, String> {
    Ok(ciphertext.to_vec())
}

pub fn unwrap_to_json_value(raw: &str) -> Option<Value> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let json_str = if let Some(rest) = trimmed.strip_prefix("go-keyring-base64:") {
        let decoded = general_purpose::STANDARD.decode(rest.trim()).ok()?;
        String::from_utf8(decoded).ok()?
    } else {
        trimmed.to_string()
    };
    serde_json::from_str::<Value>(&json_str).ok()
}

pub fn unwrap_to_json_string(raw: &str) -> Option<String> {
    let val = unwrap_to_json_value(raw)?;
    serde_json::to_string(&val).ok()
}

fn decode_jwt_email(jwt: &str) -> Option<String> {
    let mut parts = jwt.split('.');
    let _header = parts.next()?;
    let payload = parts.next()?;
    let decoded = general_purpose::URL_SAFE_NO_PAD
        .decode(payload)
        .or_else(|_| general_purpose::URL_SAFE.decode(payload))
        .ok()?;
    let val: Value = serde_json::from_slice(&decoded).ok()?;
    val.get("email")
        .and_then(|v| v.as_str())
        .map(|s| s.trim().to_string())
        .filter(|s| s.contains('@'))
}

pub fn extract_access_token(raw: &str) -> Option<String> {
    let val = unwrap_to_json_value(raw)?;
    val.get("token")
        .and_then(|t| t.get("access_token"))
        .and_then(|v| v.as_str())
        .or_else(|| val.get("access_token").and_then(|v| v.as_str()))
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

pub fn extract_email(raw: &str) -> Option<String> {
    let val = unwrap_to_json_value(raw)?;
    if let Some(s) = val.get("id_token_email").and_then(|v| v.as_str()) {
        if s.contains('@') {
            return Some(s.trim().to_string());
        }
    }
    if let Some(s) = val.get("email").and_then(|v| v.as_str()) {
        if s.contains('@') {
            return Some(s.trim().to_string());
        }
    }
    if let Some(s) = val
        .get("user")
        .and_then(|u| u.get("email"))
        .and_then(|v| v.as_str())
    {
        if s.contains('@') {
            return Some(s.trim().to_string());
        }
    }
    let jwt = val
        .get("token")
        .and_then(|t| t.get("id_token"))
        .and_then(|v| v.as_str())
        .or_else(|| val.get("id_token").and_then(|v| v.as_str()));
    jwt.and_then(decode_jwt_email)
}

pub fn extract_plan_badge(raw: &str) -> Option<String> {
    let val = unwrap_to_json_value(raw)?;
    val.get("tier_display_name")
        .and_then(|v| v.as_str())
        .map(|s| s.trim().to_uppercase())
        .filter(|s| !s.is_empty())
}

pub fn read_active_token_file_raw() -> Option<String> {
    let content = fs::read_to_string(agy_token_file_path()).ok()?;
    let trimmed = content.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

pub fn read_active_token_file_email() -> Option<String> {
    let raw = read_active_token_file_raw()?;
    extract_email(&raw)
}

pub fn capture_active_to_vault(expected_email: Option<&str>) -> Option<String> {
    let raw = read_active_token_file_raw()?;
    extract_access_token(&raw)?;
    let email = extract_email(&raw)?;
    if let Some(exp) = expected_email {
        if !exp.trim().is_empty() && !email.eq_ignore_ascii_case(exp.trim()) {
            return None;
        }
    }
    let _ = save_vault_credential(&email, &raw);
    Some(email)
}

pub fn save_vault_credential(email: &str, raw: &str) -> Result<(), String> {
    let key = email.trim().to_lowercase();
    if key.is_empty() || raw.trim().is_empty() {
        return Err("邮箱或凭据为空".to_string());
    }
    let json = unwrap_to_json_string(raw).unwrap_or_else(|| raw.trim().to_string());
    let encrypted = dpapi_encrypt(json.as_bytes())?;
    fs::create_dir_all(vault_dir()).map_err(|e| format!("无法创建保险箱目录: {e}"))?;
    let file = vault_dir().join(format!("{}.dpapi", email_hash(&key)));
    fs::write(&file, encrypted).map_err(|e| format!("保存加密凭据失败: {e}"))?;
    let mut index = load_index();
    index.insert(key.clone(), email.trim().to_string());
    save_index(&index)?;
    Ok(())
}

pub fn read_vault_credential(email: &str) -> Option<String> {
    let key = email.trim().to_lowercase();
    if key.is_empty() {
        return None;
    }
    let file = vault_dir().join(format!("{}.dpapi", email_hash(&key)));
    let encrypted = fs::read(file).ok()?;
    let decrypted = dpapi_decrypt(&encrypted).ok()?;
    String::from_utf8(decrypted).ok()
}

pub fn delete_vault_credential(email: &str) {
    let key = email.trim().to_lowercase();
    let file = vault_dir().join(format!("{}.dpapi", email_hash(&key)));
    let _ = fs::remove_file(file);
    let mut index = load_index();
    if index.remove(&key).is_some() {
        let _ = save_index(&index);
    }
}

pub fn list_vaulted_emails() -> Vec<String> {
    let index = load_index();
    let mut out: Vec<String> = index
        .iter()
        .filter(|(k, _)| vault_dir().join(format!("{}.dpapi", email_hash(k))).exists())
        .map(|(_, v)| v.clone())
        .collect();
    out.sort_by_key(|a| a.to_lowercase());
    out
}
