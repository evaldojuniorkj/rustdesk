//! The single support password, without shipping it to the customers.
//!
//! build.rs turns `RUSTDESK_SUPPORT_PASSWORD` into a public key, and only that goes into the binary.
//! The technician types the password, which gives back the secret key, and the login challenge is
//! signed with it: neither the installer nor the connection ever carries the password.

pub(crate) mod derive;

use base::message_proto::Hash;
use hbb_common::{
    bail,
    config::LocalConfig,
    password_security::{self as password, decrypt_str_or_original, encrypt_str_or_original},
    sodiumoxide::crypto::sign,
    tokio, ResultType,
};

const OPTION_SECRET_KEY: &str = "support-key";
const ENC_VERSION: &str = "00";
const ENC_MAX_LEN: usize = 256;

/// The peer's ID is signed too: a computer the technician connects to could otherwise forward another
/// customer's challenge and use the answer there.
fn login_message(id: &str, hash: &Hash) -> Vec<u8> {
    format!(
        "rustdesk-support-login-v1\0{id}\0{}\0{}",
        hash.salt, hash.challenge
    )
    .into_bytes()
}

fn public_key() -> Option<sign::PublicKey> {
    let key = option_env!("RUSTDESK_SUPPORT_PUBLIC_KEY")?;
    sign::PublicKey::from_slice(&crate::decode64(key).ok()?)
}

pub fn is_configured() -> bool {
    public_key().is_some()
}

/// The key this computer sends with its challenge; empty when it does not take the support password.
pub fn offered_key() -> Vec<u8> {
    if !password::permanent_enabled() {
        return Vec::new();
    }
    public_key().map(|key| key.0.to_vec()).unwrap_or_default()
}

/// `hash` is the one this computer sent, so its key is this build's own.
pub fn verify_login(id: &str, hash: &Hash, signature: &[u8]) -> bool {
    let Some(key) = sign::PublicKey::from_slice(&hash.support_key) else {
        return false;
    };
    sign::Signature::from_bytes(signature)
        .map(|s| sign::verify_detached(&s, &login_message(id, hash), &key))
        .unwrap_or(false)
}

/// The secret key when `password` is the support password of the peer that sent `hash`.
/// Failing to find out is an error: taking it for another password would send its hash.
pub async fn secret_from_password(
    hash: &Hash,
    password: &str,
) -> ResultType<Option<sign::SecretKey>> {
    if hash.support_key.is_empty() {
        return Ok(None);
    }
    let password = password.to_owned();
    let Some((public, secret)) =
        tokio::task::spawn_blocking(move || derive::key_pair(&password)).await?
    else {
        bail!("Falta memória neste computador para conferir a senha. Feche outros programas e conecte de novo.");
    };
    Ok((public.0[..] == hash.support_key[..]).then_some(secret))
}

/// Signs only for a peer that takes this key, over a connection whose identity was verified by our
/// own server: `id@server` leaves the identity to a server that could hand out a customer's ID.
pub fn sign_login(
    id: &str,
    hash: &Hash,
    is_secured: bool,
    typed: Option<&sign::SecretKey>,
) -> Option<Vec<u8>> {
    if hash.support_key.is_empty()
        || !is_secured
        || id.contains('@')
        || crate::is_direct_ip_access(id)
    {
        return None;
    }
    let secret = typed.cloned().or_else(saved_secret)?;
    if secret.public_key().0[..] != hash.support_key[..] {
        return None;
    }
    Some(
        sign::sign_detached(&login_message(id, hash), &secret)
            .to_bytes()
            .to_vec(),
    )
}

fn saved_secret() -> Option<sign::SecretKey> {
    let stored = LocalConfig::get_option(OPTION_SECRET_KEY);
    let key = decrypt_str_or_original(&stored, ENC_VERSION).0;
    sign::SecretKey::from_slice(&crate::decode64(key).ok()?)
}

pub fn is_remembered() -> bool {
    saved_secret().is_some()
}

pub fn remember(secret: &sign::SecretKey) -> ResultType<()> {
    let key = crate::encode64(secret);
    let stored = encrypt_str_or_original(&key, ENC_VERSION, ENC_MAX_LEN);
    if stored.is_empty() || stored == key {
        bail!("Failed to encrypt the support key");
    }
    LocalConfig::set_option(OPTION_SECRET_KEY.to_owned(), stored);
    Ok(())
}

pub fn forget() {
    LocalConfig::set_option(OPTION_SECRET_KEY.to_owned(), String::new());
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hash(key: &sign::PublicKey, challenge: &str) -> Hash {
        Hash {
            salt: "salt".to_owned(),
            challenge: challenge.to_owned(),
            support_key: key.0.to_vec().into(),
            ..Default::default()
        }
    }

    #[tokio::test]
    async fn only_the_support_password_opens_the_computer() {
        let (public, _) = derive::key_pair("senha do suporte").unwrap();
        let sent = hash(&public, "a");
        assert!(secret_from_password(&sent, "outra senha")
            .await
            .unwrap()
            .is_none());
        assert!(secret_from_password(&Hash::new(), "senha do suporte")
            .await
            .unwrap()
            .is_none());
        let secret = secret_from_password(&sent, "senha do suporte")
            .await
            .unwrap()
            .unwrap();
        let signature = sign_login("111", &sent, true, Some(&secret)).unwrap();
        assert!(verify_login("111", &sent, &signature));
        // Another customer, a replayed answer, another password and no answer at all.
        assert!(!verify_login("222", &sent, &signature));
        assert!(!verify_login("111", &hash(&public, "b"), &signature));
        assert!(!verify_login("111", &hash(&sign::gen_keypair().0, "a"), &signature));
        assert!(!verify_login("111", &sent, &[]));
        // A computer that does not take the support password.
        let mut off = sent.clone();
        off.support_key.clear();
        assert!(!verify_login("111", &off, &signature));
    }

    #[test]
    fn nothing_is_signed_for_an_unverified_peer() {
        let (public, secret) = sign::gen_keypair();
        let sent = hash(&public, "a");
        assert!(sign_login("111", &sent, true, Some(&secret)).is_some());
        assert!(sign_login("111", &sent, false, Some(&secret)).is_none());
        assert!(sign_login("192.168.0.10", &sent, true, Some(&secret)).is_none());
        assert!(sign_login("111@outro.servidor", &sent, true, Some(&secret)).is_none());
        let other = hash(&sign::gen_keypair().0, "a");
        assert!(sign_login("111", &other, true, Some(&secret)).is_none());
    }
}
