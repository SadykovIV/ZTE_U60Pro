// Included only by the isolated host fixture in test_vpn_lifecycle.py.
#[test]
fn subscription_fixture_step() {
    let root = PathBuf::from(std::env::var_os("ROOT_FIXTURE").unwrap());
    let catalog_file = root.join("catalog.json");
    let a = "00000000-0000-4000-8000-000000000001";
    let b = "00000000-0000-4000-8000-000000000002";
    let ids = [1, 2, 3, 4].map(|n| format!("00000000-0000-4000-9000-{n:012}"));
    let record = |i: usize| json!({"id": ids[i], "name": format!("Node {i}"), "proxy": {"server":"example.test"}});
    let mut other = record(2);
    other["subscription_id"] = json!(b);
    let manual = record(3);
    let sub = |id| json!({"id":id,"name":"fixture","url":"https://example.test/feed","host":"example.test"});
    let stop = || {
        let status = Command::new("/bin/sh").arg(root.join("manager.sh")).arg("disable").status().unwrap();
        if status.success() { Ok(()) } else { Err("VPN_OPERATION_FAILED") }
    };
    match std::env::var("SESSION_STEP").unwrap().as_str() {
        "stage" => {
            let mut active_profile = record(0);
            active_profile["subscription_id"] = json!(a);
            let mut renamed = record(1);
            renamed["subscription_id"] = json!(a);
            profile::rename(&mut renamed, "Local name").unwrap();
            renamed["custom_name"] = json!(true);
            let mut c = catalog::Catalog {schema_version: 2, profiles: vec![active_profile, renamed, other, manual],
                                            subscriptions: vec![sub(a), sub(b)]};
            write_catalog(&catalog_file, &c).unwrap();
            atomic(&root.join("active"), ids[0].as_bytes()).unwrap();
            let targets = c.delete_subscription(a).unwrap();
            assert_eq!(targets, [ids[0].clone(), ids[1].clone()].into_iter().collect());
            // Lose the acknowledgement after OFF. The durable next catalog must survive.
            assert_eq!(commit_deletion(&c, &targets, &root, || { stop()?; Err("VPN_OPERATION_FAILED") }),
                       Err("VPN_OPERATION_FAILED"));
            assert!(root.join(DELETION_PENDING).is_file());
        }
        "recover" => {
            finish_deletion(&root, stop).unwrap();
            let mut c = read_catalog(&catalog_file).unwrap();
            let targets = c.delete_subscription(a).unwrap();
            assert!(targets.is_empty());
            commit_deletion(&c, &targets, &root, || panic!("replayed OFF")).unwrap();
        }
        "reconnect" => {
            finish_deletion(&root, || panic!("already committed")).unwrap();
            let c = read_catalog(&catalog_file).unwrap();
            assert_eq!(c.profiles, vec![other, manual]);
            assert_eq!(c.subscriptions, vec![sub(b)]);
            assert_eq!(active_at(&root.join("active")).unwrap(), "");
            assert!(!root.join("config.json").exists());
            assert!(root.join("runtime-disabled").exists());
        }
        _ => panic!("unknown fixture step"),
    }
}
