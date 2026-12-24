use super::LoginConfigHandler;

#[derive(Default, PartialEq, Eq)]
pub(super) enum LoginMethod {
    #[default]
    Automatic,
    RequestApproval,
}

impl LoginConfigHandler {
    pub(crate) fn set_login_method(&mut self, method: &str) -> bool {
        self.login_method = match method {
            "request-approval" => LoginMethod::RequestApproval,
            _ => return false,
        };
        true
    }

    pub(crate) fn skips_saved_password(&self) -> bool {
        self.login_method != LoginMethod::Automatic
    }

    pub(crate) fn get_login_method(&self) -> &'static str {
        match self.login_method {
            LoginMethod::Automatic => "",
            LoginMethod::RequestApproval => "request-approval",
        }
    }
}

#[cfg(all(test, feature = "flutter"))]
mod tests {
    use crate::{
        client,
        flutter::FlutterHandler,
        support_key::{self, derive},
        ui_session_interface::Session,
    };
    use base::message_proto::{Hash, LoginRequest, Message, PeerInfo};
    use hbb_common::{
        config::PeerConfig,
        protobuf::Message as _,
        rendezvous_proto::ConnType,
        sodiumoxide::crypto::{secretbox, sign},
        tcp::FramedStream,
        tokio, Stream,
    };
    use sha2::{Digest, Sha256};

    async fn connection() -> (Stream, Stream) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let client = tokio::net::TcpStream::connect(addr).await.unwrap();
        let (socket, addr) = listener.accept().await.unwrap();
        (
            Stream::Tcp(FramedStream::from(client, listener.local_addr().unwrap())),
            Stream::Tcp(FramedStream::from(socket, addr)),
        )
    }

    async fn received_password(peer: &mut Stream) -> Vec<u8> {
        let bytes = peer.next_timeout(3000).await.unwrap().unwrap();
        Message::parse_from_bytes(&bytes)
            .unwrap()
            .login_request()
            .password
            .to_vec()
    }

    #[test]
    fn session_creation_initializes_login_method() {
        let remote_id = hbb_common::config::LocalConfig::get_remote_id();
        for method in ["", "request-approval"] {
            let session_id = uuid::Uuid::new_v4();
            let result = crate::flutter_ffi::session_add_sync(
                session_id,
                format!("login-method-init-{}", session_id),
                false,
                false,
                false,
                false,
                false,
                String::new(),
                false,
                String::new(),
                false,
                None,
                method.to_owned(),
            );
            let monitor_session_id = uuid::Uuid::new_v4();
            let monitor_result = crate::flutter_ffi::session_add_existed_sync(
                format!("login-method-init-{}", session_id),
                monitor_session_id,
                vec![0],
                false,
            );
            let methods = [session_id, monitor_session_id].map(|id| {
                crate::flutter_ffi::session_get_common_sync(
                    id,
                    "login_method".to_owned(),
                    String::new(),
                )
                .0
            });
            crate::flutter::sessions::remove_session_by_session_id(&monitor_session_id);
            let session = crate::flutter::sessions::remove_session_by_session_id(&session_id);
            hbb_common::config::LocalConfig::set_remote_id(&remote_id);
            assert!(result.0.is_empty(), "{}", result.0);
            assert!(monitor_result.0.is_empty(), "{}", monitor_result.0);
            assert_eq!(methods, [Some(method.to_owned()), Some(method.to_owned())]);
            let session = session.unwrap();
            let request = session
                .lc
                .read()
                .unwrap()
                .create_login_msg(String::new(), String::new(), vec![1; 32]);
            assert_eq!(
                request.login_request().password.is_empty(),
                method == "request-approval"
            );
        }
    }

    #[tokio::test]
    async fn configured_passwords_are_skipped_only_for_the_selected_connection() {
        for conn_type in [
            ConnType::DEFAULT_CONN,
            ConnType::FILE_TRANSFER,
            ConnType::VIEW_CAMERA,
            ConnType::PORT_FORWARD,
            ConnType::RDP,
            ConnType::TERMINAL,
        ] {
            for skip in [false, true] {
                let session = Session::<FlutterHandler>::default();
                {
                    let mut lc = session.lc.write().unwrap();
                    lc.id = format!("skip-saved-password-test-{}", uuid::Uuid::new_v4());
                    lc.conn_type = conn_type;
                    lc.config.password = vec![1; 32];
                    lc.password = vec![2; 32];
                    lc.shared_password = Some("shared password".into());
                    let token = lc.get_conn_token();
                    if skip {
                        assert!(lc.set_login_method("request-approval"));
                    }
                    assert_eq!(lc.get_conn_token(), token);
                    let request = lc.create_login_msg(String::new(), String::new(), vec![4; 32]);
                    assert_eq!(request.login_request().password.is_empty(), skip);
                }
                let (mut stream, mut peer) = connection().await;
                assert!(
                    client::handle_hash(
                        session.lc.clone(),
                        "preset password",
                        Hash {
                            salt: "salt".into(),
                            challenge: "challenge".into(),
                            ..Default::default()
                        },
                        &session,
                        &mut Default::default(),
                        &mut stream,
                    )
                    .await
                );
                let password = received_password(&mut peer).await;
                assert_eq!(password.is_empty(), skip);
            }
        }
    }

    #[tokio::test]
    async fn admin_terminal_waits_for_os_credentials_before_requesting_approval() {
        let session = Session::<FlutterHandler>::default();
        {
            let mut lc = session.lc.write().unwrap();
            lc.conn_type = ConnType::TERMINAL;
            lc.is_terminal_admin = true;
            assert!(lc.set_login_method("request-approval"));
        }
        let (mut stream, mut peer) = connection().await;
        let mut trust = Default::default();
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "preset password",
                Hash::default(),
                &session,
                &mut trust,
                &mut stream,
            )
            .await
        );
        assert!(peer.next_timeout(50).await.is_none());
        client::handle_login_from_ui(
            session.lc.clone(),
            "administrator".into(),
            "os password".into(),
            String::new(),
            false,
            &mut trust,
            &mut stream,
        )
        .await
        .unwrap();
        let bytes = peer.next_timeout(3000).await.unwrap().unwrap();
        let message = Message::parse_from_bytes(&bytes).unwrap();
        let login = message.login_request();
        assert!(login.password.is_empty());
        assert_eq!(login.os_login.username, "administrator");
        assert_eq!(login.os_login.password, "os password");
    }

    #[test]
    fn request_approval_does_not_save_personal_ab_password() {
        for request_approval in [false, true] {
            let mut lc = client::LoginConfigHandler::default();
            lc.id = format!("request-approval-ab-password-test-{}", uuid::Uuid::new_v4());
            lc.password = vec![3; 32];
            lc.password_source = client::PasswordSource::PersonalAb(lc.password.clone());
            if request_approval {
                assert!(lc.set_login_method("request-approval"));
            }
            lc.handle_peer_info(&PeerInfo::default());
            let saved = PeerConfig::load(&lc.id).password;
            PeerConfig::remove(&lc.id);
            assert_eq!(
                saved,
                if request_approval {
                    Vec::new()
                } else {
                    lc.password
                }
            );
        }
    }

    #[tokio::test]
    async fn request_approval_preserves_saved_password() {
        let (mut stream, mut peer) = connection().await;
        let id = format!("skip-saved-password-test-{}", uuid::Uuid::new_v4());
        let mut config = PeerConfig::default();
        config.password = vec![3; 32];
        config.store(&id);
        let session = Session::<FlutterHandler>::default();
        {
            let mut lc = session.lc.write().unwrap();
            lc.initialize(
                id.clone(),
                ConnType::DEFAULT_CONN,
                None,
                false,
                None,
                None,
                None,
                "",
            );
            assert!(!lc.set_login_method("password"));
            assert!(lc.set_login_method("request-approval"));
        }
        assert!(
            client::handle_hash(
                session.lc.clone(),
                "",
                Hash::default(),
                &session,
                &mut Default::default(),
                &mut stream,
            )
            .await
        );
        let first = received_password(&mut peer).await;
        assert!(first.is_empty());
        session
            .lc
            .write()
            .unwrap()
            .handle_peer_info(&PeerInfo::default());
        let saved = PeerConfig::load(&id).password;
        PeerConfig::remove(&id);
        assert_eq!(saved, config.password);
    }

    /// A session with a customer that takes the support password, and the customer's end.
    async fn customer(id: &str, is_secured: bool) -> (Session<FlutterHandler>, Hash, Stream, Stream) {
        let session = Session::<FlutterHandler>::default();
        session.lc.write().unwrap().id = id.to_owned();
        let (mut stream, mut peer) = connection().await;
        if is_secured {
            let key = secretbox::gen_key();
            stream.set_key(key.clone());
            peer.set_key(key);
        }
        let hash = Hash {
            salt: "salt".into(),
            challenge: "challenge".into(),
            support_key: support_keys().0 .0.to_vec().into(),
            ..Default::default()
        };
        (session, hash, stream, peer)
    }

    fn support_keys() -> (sign::PublicKey, sign::SecretKey) {
        derive::key_pair("senha do suporte").unwrap()
    }

    async fn received_login(peer: &mut Stream) -> LoginRequest {
        let bytes = peer.next_timeout(3000).await.unwrap().unwrap();
        Message::parse_from_bytes(&bytes)
            .unwrap()
            .login_request()
            .clone()
    }

    #[tokio::test]
    async fn typed_support_password_is_only_used_by_id_over_a_secure_connection() {
        for (id, is_secured, is_accepted) in [
            ("111", true, true),
            ("111", false, false),
            ("192.168.0.10", true, false),
            ("111@outro.servidor", true, false),
        ] {
            let (session, hash, mut stream, mut peer) = customer(id, is_secured).await;
            let mut trust = Default::default();
            assert!(
                client::handle_hash(
                    session.lc.clone(),
                    "",
                    hash.clone(),
                    &session,
                    &mut trust,
                    &mut stream,
                )
                .await
            );
            // Nothing typed yet: the customer can only click to accept.
            let login = received_login(&mut peer).await;
            assert!(login.password.is_empty() && login.support_signature.is_empty());

            let was_remembered = support_key::is_remembered();
            let result = client::handle_login_from_ui(
                session.lc.clone(),
                String::new(),
                String::new(),
                "senha do suporte".into(),
                !is_accepted,
                &mut trust,
                &mut stream,
            )
            .await;
            assert_eq!(result.is_ok(), is_accepted, "{id} {is_secured}");
            if is_accepted {
                let login = received_login(&mut peer).await;
                assert!(login.password.is_empty());
                assert!(support_key::verify_login(id, &hash, &login.support_signature));
            } else {
                assert!(peer.next_timeout(50).await.is_none());
                assert_eq!(support_key::is_remembered(), was_remembered);
            }
        }
    }

    #[tokio::test]
    async fn request_approval_never_uses_the_support_password() {
        for is_terminal_admin in [false, true] {
            let (session, hash, mut stream, mut peer) = customer("111", true).await;
            {
                let mut lc = session.lc.write().unwrap();
                lc.support_secret = Some(support_keys().1);
                assert!(lc.set_login_method("request-approval"));
                if is_terminal_admin {
                    lc.conn_type = ConnType::TERMINAL;
                    lc.is_terminal_admin = true;
                }
            }
            let mut trust = Default::default();
            assert!(
                client::handle_hash(
                    session.lc.clone(),
                    "",
                    hash,
                    &session,
                    &mut trust,
                    &mut stream,
                )
                .await
            );
            if is_terminal_admin {
                client::handle_login_from_ui(
                    session.lc.clone(),
                    "administrator".into(),
                    "os password".into(),
                    String::new(),
                    false,
                    &mut trust,
                    &mut stream,
                )
                .await
                .unwrap();
            }
            let login = received_login(&mut peer).await;
            assert!(login.password.is_empty() && login.support_signature.is_empty());
        }
    }

    #[tokio::test]
    async fn customer_own_password_keeps_working_next_to_the_support_password() {
        // By IP too, where the support password is refused.
        let (session, hash, mut stream, mut peer) = customer("192.168.0.10", false).await;
        session.lc.write().unwrap().set_hash(hash);
        client::handle_login_from_ui(
            session.lc.clone(),
            String::new(),
            String::new(),
            "senha do cliente".into(),
            true,
            &mut Default::default(),
            &mut stream,
        )
        .await
        .unwrap();
        let login = received_login(&mut peer).await;
        let salted = Sha256::digest(b"senha do clientesalt");
        let expected = Sha256::digest([&salted[..], b"challenge"].concat());
        assert_eq!(login.password[..], expected[..]);
        assert!(login.support_signature.is_empty());
        assert!(session.lc.read().unwrap().remember);
        // The box that remembers opens unticked, as it could be the support password this time.
        assert!(!session.get_remember());
    }
}
