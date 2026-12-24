# Design: support password together with the customer's password

Date: 2026-11-23
Status: approved in the conversation (approach A).

## Intent and why

The support team installs the customer edition on its customers' computers and wants to reach them with one default support password, without anyone clicking to accept. A customer who sets a password of their own in the app keeps it, and both passwords open the connection.

## Goals

- The installer of the customer edition carries one support password, the same for every customer.
- The support password works whether or not the customer set their own password.
- Built without the password, the app behaves exactly as before.

## Non-goals and anti-goals

- The password never goes into the repository; it is public on GitHub.
- No change to the click-to-accept flow, to the throttling of wrong attempts, or to stock RustDesk.
- No server-side or per-customer password management.

## Approaches

- **A, chosen. Read the password at compile time.** `option_env!("RUSTDESK_SUPPORT_PASSWORD")` bakes it into the binary. `validate_password` tries it after the existing checks fail. With no variable at build time, nothing changes.
- **B. Reuse RustDesk's preset password** (`HARD_SETTINGS["password"]`). Today it is either the preset or the local password, never both. Changing that touches the shared auth logic, the salt selection and the UI tips. Rejected as too invasive.
- **C. Pass the password through Flutter (dart-define plus a new FFI call).** It is more plumbing, and the check stays in Rust anyway. Rejected.

## Design

- **The hook.** A thin hook at the end of `Connection::validate_password` in `src/server/connection.rs`. It runs only when permanent passwords are allowed, under the same condition as the existing check.
- **How it checks.** It uses `validate_password_plain`, which hashes with the salt already sent to the peer, so it works with and without a local password.
- **Accepting.** On success the audit records `PermanentPassword` and an info line is logged once per login.
- **The helper.** `support_password_matches(Option<&str>, impl Fn(&str) -> bool)` holds the rule: no variable or an empty value never matches. It is unit-tested.
- **The builds.** Set the variable only when building the customer edition. Cargo rebuilds when its value changes.

## Fix of 2026-11-24: unattended on from install

- **The bug.** A customer with no password of their own was never asked for one. Before any password check, the login sees approve mode "both" with no valid local password and tells the peer to wait for a click (`LOGIN_MSG_NO_PASSWORD_ACCESS`). That gate now also passes when a support password is baked in and permanent passwords are enabled.
- **The UI.**
  - The lock next to "Seu endereço" and the unattended tile left the customer home; the option lives only in Configurações → Segurança.
  - With a support password (`mainGetCommon("support-password-set")`), the switch reads approve mode. It is on unless the mode is `click`, so it is on from install. Turning it off stores `click` and keeps both passwords. Below it, the customer may create, change or remove a password of their own.
  - Builds without a support password keep the old switch, which sets or clears the permanent password.
- **Startup preset.** The startup preset no longer forces the approve mode, which would undo the switch on every launch. Its default, empty, is the value the preset used to force.
- **Admin rights.** On Windows the installed app runs as a service, so the technician can operate elevated windows (UAC). Changing Segurança on an installed app still asks for admin rights or the unlock PIN.

## Change of 2026-12-24: the password stays out of the installer

- **Why.** The password was in plain text inside the customer binary, so one installer was enough to open every customer.
- **The build.** `RUSTDESK_SUPPORT_PASSWORD` stays the only setting. `build.rs` derives an ed25519 key pair from it (argon2id, `src/support_key/derive.rs`) and hands only the public key to the compiler. It warns about passwords under 12 characters.
- **The login.** The customer sends the public key with its challenge (`Hash.support_key`). The technician's app derives the secret key from the typed password and signs the challenge together with the customer's ID (`LoginRequest.support_signature`). This replaces `support_password_matches`.
- **When it cannot sign.** Typing the support password over an IP address, `id@server` or an unsecured connection sends nothing and shows an error. So does running out of memory while deriving the key. "Request approval" sessions never use the support password, not even a remembered one.
- **Remembering.** "Remember password" keeps the secret key on the technician's computer and applies to every customer; the dialog says so, and its box starts unticked for customers that take the support password. Configurações → Segurança can forget it. The key is encrypted only with this machine's identifier, so whoever can read the technician's files on that computer can recover it.
- **Compatibility.** Customers with an older installer still take their old password, typed in the same dialog.
- **The editions.** `build.py` passes the password to the compiler only when `START_X_DEV_EDITION` is `customer`, and prints a warning when it leaves it out. Running `cargo build` directly skips this check.

What the technician's app sends:

| Case | Sent |
| --- | --- |
| Support password, new customer, by ID on our server, secured | The signature. Neither the password nor its hash. |
| Support password, new customer, by IP, `id@server` or unsecured | Nothing. |
| Support password, older customer | RustDesk's usual fast hash of the password (SHA-256 with the customer's salt and challenge). |
| The customer's own password | The same usual hash, by ID or by IP. |
| "Request approval" | No password, hash or signature. |

## Known limits

- The public key allows guessing passwords offline. Each guess is slow and takes 256 MB of memory, but the password must still be long and random.
- A tampered customer, or anyone answering at an IP address, can leave out `Hash.support_key` and pass for an older installer. The typed password then goes as the fast hash, which is much easier to guess offline. This is the price of still reaching older installers.
- The hash of the old password, remembered for a customer before its update, is still sent on its own when the app connects again: it looks the same as the hash of a customer's own password. The new customer refuses it, and signing in with the typed support password deletes it from this computer. A copy in the personal address book is not deleted. A remembered support key is used first, so the hash is not sent when the app can sign.
- A technician's app older than this change cannot use the support password on a new customer. Update the technicians first.
- The support password works only by ID on our own server, because the identity behind an IP address or `id@server` cannot be verified.
- Cargo writes the value of `RUSTDESK_SUPPORT_PASSWORD` in plain text under `target/` on the build computer. Treat that folder as secret.
- The password in use before this change was kept (user's decision), although older installers carry it in plain text.
- Whoever knows the password keeps access until customers get an installer with a new one.
- The connection window still appears on every connection; it closes by itself once the password is accepted.
- Customers who already installed need the new installer.
