// No console window popping up on Windows when Korie desktop runs it (its output still reaches Korie).
#![cfg_attr(windows, windows_subsystem = "windows")]

//! korie-adb: the small helper Korie desktop uses to reach TVs over the network.
//!
//! It speaks Android's debugging protocol itself through libadb (MIT), so Korie needs no copy of
//! Google's adb. Every command prints one JSON object per line on stdout; errors are
//! `{"error": "..."}` with exit code 1.
//!
//!   korie-adb discover SECONDS
//!       TVs announcing Wireless debugging (connect and pairing ports) or Network debugging.
//!   korie-adb pair KEYDIR HOST:PORT CODE
//!       Pairs with the 6-digit code from "Pair device with pairing code".
//!   korie-adb shell KEYDIR HOST:PORT COMMAND
//!       Runs one command; prints {"out": "..."}.
//!   korie-adb install KEYDIR HOST:PORT APK
//!       Copies the APK to the TV and installs it (keeps its data).

use std::path::Path;
use std::time::Duration;

use libadb::keys::rsa::rand_core::OsRng;
use libadb::keys::{store, AdbKey, KeyName};
use libadb::sync::{self, FileMode};
use libadb::transport::tls::MaybeTls;
use libadb::{Connection, ConnectionConfig, Feature, HostBanner, TlsClientConfig, TlsIdentity, TokioTcp};
use serde_json::json;

type Error = Box<dyn std::error::Error>;
type Conn = Connection<MaybeTls<TokioTcp>>;

/// How long to wait for someone to answer "Allow debugging?" on the TV.
const ANSWER_TIME: Duration = Duration::from_secs(60);

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().expect("runtime");
    let result = rt.block_on(run(&args));
    if let Err(e) = result {
        println!("{}", json!({ "error": e.to_string() }));
        std::process::exit(1);
    }
}

async fn run(args: &[String]) -> Result<(), Error> {
    let arg = |i: usize| args.get(i).map(String::as_str).ok_or_else(|| Error::from(usage()));
    match arg(1)? {
        "discover" => discover(arg(2)?.parse().unwrap_or(4)),
        "pair" => pair(arg(2)?, arg(3)?, arg(4)?).await,
        "shell" => {
            let mut conn = connect(arg(2)?, arg(3)?).await?;
            let out = shell(&mut conn, arg(4)?).await?;
            println!("{}", json!({ "out": out }));
            Ok(())
        }
        "install" => install(arg(2)?, arg(3)?, arg(4)?).await,
        _ => Err(usage().into()),
    }
}

fn usage() -> String {
    "usage: korie-adb discover SECONDS | pair KEYDIR HOST:PORT CODE | shell KEYDIR HOST:PORT COMMAND | install KEYDIR HOST:PORT APK".into()
}

/// Korie's own key, kept in Korie's folder so each TV remembers this PC after the first time.
fn key(dir: &str) -> Result<AdbKey, Error> {
    let host = hostname::get().map(|h| h.to_string_lossy().into_owned()).unwrap_or_else(|_| "PC".into());
    let name = format!("Korie@{}", host.replace(|c: char| !c.is_ascii_alphanumeric() && c != '-', ""));
    // The folder and a new key are made here: libadb's own way creates the folder one part at a
    // time from the drive, and on Windows creating "C:\" fails with "Access is denied".
    std::fs::create_dir_all(dir)?;
    let file = Path::new(dir).join("adbkey");
    if !file.exists() {
        let key = AdbKey::generate(&mut OsRng, KeyName::new(&name)?)?;
        std::fs::write(&file, key.to_pkcs8_pem()?.as_bytes())?;
    }
    Ok(store::load_or_generate(Path::new(dir), &mut OsRng, KeyName::new(&name)?)?)
}

async fn tcp(target: &str) -> Result<TokioTcp, Error> {
    let stream = tokio::time::timeout(Duration::from_secs(8), tokio::net::TcpStream::connect(target))
        .await
        .map_err(|_| "the TV did not answer")??;
    stream.set_nodelay(true)?;
    Ok(TokioTcp::new(stream))
}

/// Connects, over TLS when the TV asks for it (Wireless debugging) or plain (Network debugging).
async fn connect(keydir: &str, target: &str) -> Result<Conn, Error> {
    let key = key(keydir)?;
    let identity = TlsIdentity::from_key(&key, &mut OsRng)?;
    let tls = TlsClientConfig::adb(&identity)?;
    let transport = MaybeTls::plain(tcp(target).await?);
    let banner = HostBanner::Features(&[Feature::ShellV2, Feature::StatV2, Feature::SendrecvV2, Feature::DelayedAck]);
    let conn = tokio::time::timeout(ANSWER_TIME, Connection::connect_tls(transport, key, banner, ConnectionConfig::new(), &tls))
        .await
        .map_err(|_| "the TV did not allow debugging in time")?
        .map_err(|e| format!("connect: {e}"))?;
    Ok(conn)
}

async fn shell(conn: &mut Conn, command: &str) -> Result<String, Error> {
    let mut buf = vec![0u8; 4 << 20];
    let n = libadb::exec::exec(conn, command, &mut buf).await.map_err(|e| format!("shell: {e}"))?;
    Ok(String::from_utf8_lossy(&buf[..n]).into_owned())
}

async fn pair(keydir: &str, target: &str, code: &str) -> Result<(), Error> {
    if code.len() != 6 || !code.bytes().all(|b| b.is_ascii_digit()) {
        return Err("the pairing code is six digits".into());
    }
    let key = key(keydir)?;
    let identity = TlsIdentity::from_key(&key, &mut OsRng)?;
    let tls = TlsClientConfig::adb(&identity)?;
    let mut transport = MaybeTls::plain(tcp(target).await?);
    let paired = tokio::time::timeout(Duration::from_secs(20), libadb::pairing::pair(&mut transport, &tls, &key, code, &mut OsRng))
        .await
        .map_err(|_| "pairing took too long")?
        .map_err(|e| format!("pair: {e}"))?;
    println!("{}", json!({ "paired": paired.guid.to_string() }));
    Ok(())
}

async fn install(keydir: &str, target: &str, apk: &str) -> Result<(), Error> {
    let data = std::fs::read(apk)?;
    let mut conn = connect(keydir, target).await?;
    let remote = "/data/local/tmp/korie-install.apk";
    {
        let mut buf = vec![0u8; 64 << 10];
        let mut s = sync::open(&mut conn, &mut buf).await.map_err(|e| format!("sync: {e}"))?;
        s.send(remote, FileMode(0o100644), 0, &data).await.map_err(|e| format!("copy: {e}"))?;
        s.quit().await.map_err(|e| format!("copy: {e}"))?;
    }
    let out = shell(&mut conn, &format!("pm install -r -g {remote}; rm -f {remote}")).await?;
    if !out.contains("Success") {
        return Err(format!("install: {}", out.trim()).into());
    }
    println!("{}", json!({ "installed": true }));
    Ok(())
}

/// Lists what the network announces for a few seconds. Wireless debugging announces
/// `_adb-tls-connect` (and `_adb-tls-pairing` while the pairing screen is open); some TVs announce
/// Network debugging as `_adb`.
fn discover(seconds: u64) -> Result<(), Error> {
    use mdns_sd::{ServiceDaemon, ServiceEvent};
    let mdns = ServiceDaemon::new()?;
    let kinds = [("_adb-tls-connect._tcp.local.", "connect"), ("_adb-tls-pairing._tcp.local.", "pairing"), ("_adb._tcp.local.", "network")];
    let receivers: Vec<_> = kinds.iter().map(|(t, k)| mdns.browse(t).map(|r| (r, *k))).collect::<Result<_, _>>()?;
    let end = std::time::Instant::now() + Duration::from_secs(seconds);
    let mut seen = std::collections::HashSet::new();
    while std::time::Instant::now() < end {
        for (rx, kind) in &receivers {
            while let Ok(ev) = rx.try_recv() {
                if let ServiceEvent::ServiceResolved(info) = ev {
                    for ip in info.get_addresses_v4() {
                        let line = json!({ "kind": kind, "name": info.get_fullname(), "host": ip.to_string(), "port": info.get_port() });
                        if seen.insert(line.to_string()) {
                            println!("{line}");
                        }
                    }
                }
            }
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    let _ = mdns.shutdown();
    Ok(())
}
