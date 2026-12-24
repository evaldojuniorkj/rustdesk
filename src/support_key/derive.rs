// Also compiled into build.rs, which turns the support password into the public key below.
use hbb_common::sodiumoxide::crypto::{pwhash::argon2id13, sign};

/// Slow on purpose: whoever extracts the public key can only guess passwords one by one.
/// Changing the salt or the limits locks the support out of the customers already installed.
pub fn key_pair(password: &str) -> Option<(sign::PublicKey, sign::SecretKey)> {
    let salt = argon2id13::Salt(*b"startx-support-1");
    let mut seed = [0; sign::SEEDBYTES];
    argon2id13::derive_key(
        &mut seed,
        password.trim().as_bytes(),
        &salt,
        argon2id13::OPSLIMIT_MODERATE,
        argon2id13::MEMLIMIT_MODERATE,
    )
    .ok()?;
    Some(sign::keypair_from_seed(&sign::Seed(seed)))
}
