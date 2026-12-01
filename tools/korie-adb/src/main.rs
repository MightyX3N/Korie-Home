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
//!   korie-adb install KEYDIR HOST:PORT FILE...
//!       Installs one app on the TV (keeps its data): an .apk, the .apk files of a split app, or a
//!       split-app bundle (.apks from SAI or bundletool, .xapk, .apkm). A bundle's game data (.obb)
//!       goes to the TV's Android/obb. Grants nothing: Korie desktop asks which permissions to give.
//!       Prints {"installed": PACKAGE, "apks": N, "obbs": N}.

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
        "install" => install(arg(2)?, arg(3)?, args.get(4..).filter(|f| !f.is_empty()).ok_or_else(|| Error::from(usage()))?).await,
        _ => Err(usage().into()),
    }
}

fn usage() -> String {
    "usage: korie-adb discover SECONDS | pair KEYDIR HOST:PORT CODE | shell KEYDIR HOST:PORT COMMAND | install KEYDIR HOST:PORT FILE...".into()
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

/// One file to put on the TV: an APK of the app, or a game data file for Android/obb.
struct Part {
    name: String,
    data: Vec<u8>,
}

/// The APKs (and .obb game data) in the given files: .apk files as they are, and every APK inside a
/// bundle (.apks, .xapk, .apkm, or any .zip of APKs).
fn parts(files: &[String]) -> Result<(Vec<Part>, Vec<Part>), Error> {
    let (mut apks, mut obbs) = (Vec::new(), Vec::new());
    for file in files {
        let path = Path::new(file);
        let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| file.clone());
        let lower = name.to_lowercase();
        if lower.ends_with(".apk") {
            apks.push(Part { name, data: std::fs::read(path)? });
            continue;
        }
        let mut zip = zip::ZipArchive::new(std::fs::File::open(path)?).map_err(|_| format!("not an app or app bundle: {name}"))?;
        let mut found = Vec::new();
        for i in 0..zip.len() {
            let mut entry = zip.by_index(i).map_err(|e| format!("{name}: {e}"))?;
            if entry.is_dir() {
                continue;
            }
            let inner = entry.name().to_string();
            let l = inner.to_lowercase();
            if !(l.ends_with(".apk") || l.ends_with(".obb")) {
                continue;
            }
            let mut data = Vec::with_capacity(entry.size() as usize);
            std::io::copy(&mut entry, &mut data).map_err(|e| {
                if e.to_string().to_lowercase().contains("password") || e.to_string().to_lowercase().contains("encrypt") {
                    "that bundle is encrypted. Download it again (new .apkm files are not), or use its .apk files".to_string()
                } else {
                    format!("{name}: {e}")
                }
            })?;
            found.push(Part { name: inner, data });
        }
        // bundletool's .apks also carries standalone APKs for old Android: the split ones are enough.
        let split = found.iter().any(|p| p.name.to_lowercase().ends_with(".apk") && !p.name.starts_with("standalones/"));
        for p in found {
            if p.name.to_lowercase().ends_with(".obb") {
                obbs.push(p);
            } else if !(split && p.name.starts_with("standalones/")) {
                apks.push(p);
            }
        }
    }
    if apks.is_empty() {
        return Err("no app (.apk) in that file".into());
    }
    Ok((apks, obbs))
}

/// The app an APK belongs to and whether it is a split part: from its AndroidManifest.xml
/// (Android's binary XML, read with axmldecoder, MIT/Apache-2.0).
fn manifest_of(apk: &[u8]) -> Option<(String, bool)> {
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(apk)).ok()?;
    let mut entry = zip.by_name("AndroidManifest.xml").ok()?;
    let mut data = Vec::new();
    std::io::copy(&mut entry, &mut data).ok()?;
    let doc = axmldecoder::parse(&data).ok()?;
    match doc.get_root() {
        Some(axmldecoder::Node::Element(e)) => {
            let a = e.get_attributes();
            Some((a.get("package")?.clone(), a.contains_key("split")))
        }
        _ => None,
    }
}

/// The processor types a split APK can be made for, as split names spell them.
const ABIS: [&str; 5] = ["arm64_v8a", "armeabi_v7a", "armeabi", "x86_64", "x86"];

/// The processor type a split APK is for, if it is one of those.
fn abi_of(name: &str) -> Option<&'static str> {
    let n = name.to_lowercase().replace('-', "_");
    let stem = n.trim_end_matches(".apk");
    ABIS.iter().copied().find(|a| stem.ends_with(&format!(".{a}")) || stem.ends_with(&format!("_{a}")) || stem == *a)
}

/// Bundles carry one split per processor type: keeps the one this TV runs best (the first of its
/// ABI list that the bundle has), and drops the others, which Android refuses or never uses.
fn for_this_tv(apks: Vec<Part>, abilist: &str) -> Vec<Part> {
    let have: Vec<&str> = apks.iter().filter_map(|p| abi_of(&p.name)).collect();
    let pick = abilist.split(',').map(|a| a.trim().replace('-', "_")).find(|a| have.iter().any(|h| h == a));
    match pick {
        Some(pick) => apks.into_iter().filter(|p| abi_of(&p.name).is_none_or(|a| a == pick)).collect(),
        None => apks,
    }
}

async fn push(conn: &mut Conn, remote: &str, data: &[u8]) -> Result<(), Error> {
    let mut buf = vec![0u8; 64 << 10];
    let mut s = sync::open(conn, &mut buf).await.map_err(|e| format!("sync: {e}"))?;
    s.send(remote, FileMode(0o100644), 0, data).await.map_err(|e| format!("copy: {e}"))?;
    s.quit().await.map_err(|e| format!("copy: {e}"))?;
    Ok(())
}

/// Copies the app to the TV and installs it: one APK as it is, a split app in one install session.
async fn install(keydir: &str, target: &str, files: &[String]) -> Result<(), Error> {
    let (apks, obbs) = parts(files)?;
    let mut conn = connect(keydir, target).await?;
    let abilist = shell(&mut conn, "getprop ro.product.cpu.abilist").await?;
    let apks = for_this_tv(apks, &abilist);
    let dir = "/data/local/tmp/korie-install";
    shell(&mut conn, &format!("rm -rf {dir}; mkdir -p {dir}")).await?;
    let mut remote = Vec::new();
    for (i, p) in apks.iter().enumerate() {
        let r = format!("{dir}/{i}.apk");
        push(&mut conn, &r, &p.data).await?;
        remote.push((r, p.data.len()));
    }
    // The app's package, from its base APK (the one that isn't a split part).
    let package = apks.iter().filter_map(|p| manifest_of(&p.data)).find(|(_, split)| !split).or_else(|| apks.iter().find_map(|p| manifest_of(&p.data))).map(|(p, _)| p);
    // Korie itself gets its permissions as before (Allow Everything gives the rest); other apps get
    // none here: Korie desktop asks which to give.
    let grant = if package.as_deref() == Some("io.github.mightyx3n.korie") { " -g" } else { "" };
    let out = if remote.len() == 1 {
        shell(&mut conn, &format!("pm install -r{grant} {}", remote[0].0)).await?
    } else {
        // A split app: one install session with every part, committed together.
        let total: usize = remote.iter().map(|r| r.1).sum();
        let created = shell(&mut conn, &format!("pm install-create -r{grant} -S {total}")).await?;
        let session = created
            .split(|c: char| !c.is_ascii_digit())
            .find(|n| !n.is_empty())
            .ok_or_else(|| format!("install: {}", created.trim()))?
            .to_string();
        let mut failed = None;
        for (i, (r, size)) in remote.iter().enumerate() {
            let w = shell(&mut conn, &format!("pm install-write -S {size} {session} {i}.apk {r}")).await?;
            if !w.contains("Success") {
                failed = Some(w);
                break;
            }
        }
        match failed {
            Some(w) => {
                shell(&mut conn, &format!("pm install-abandon {session}")).await?;
                w
            }
            None => shell(&mut conn, &format!("pm install-commit {session}")).await?,
        }
    };
    shell(&mut conn, &format!("rm -rf {dir}")).await?;
    if !out.contains("Success") {
        return Err(format!("install: {}", out.trim()).into());
    }
    for o in &obbs {
        // Bundles keep game data as Android/obb/PACKAGE/main.N.PACKAGE.obb.
        let rel = o.name.trim_start_matches('/');
        let rel = rel.find("Android/obb/").map(|i| &rel[i..]).unwrap_or(rel);
        let remote = format!("/sdcard/{rel}");
        if let Some(parent) = Path::new(&remote).parent() {
            shell(&mut conn, &format!("mkdir -p '{}'", parent.display())).await?;
        }
        push(&mut conn, &remote, &o.data).await?;
    }
    println!("{}", json!({ "installed": package, "apks": apks.len(), "obbs": obbs.len() }));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn part(name: &str) -> Part {
        Part { name: name.into(), data: vec![] }
    }

    #[test]
    fn keeps_the_tvs_processor_split() {
        let apks = vec![
            part("base.apk"),
            part("split_config.arm64_v8a.apk"),
            part("split_config.armeabi_v7a.apk"),
            part("split_config.x86.apk"),
            part("split_config.xhdpi.apk"),
            part("splits/base-arm64_v8a.apk"),
        ];
        let kept: Vec<String> = for_this_tv(apks, "armeabi-v7a,armeabi").into_iter().map(|p| p.name).collect();
        assert_eq!(kept, ["base.apk", "split_config.armeabi_v7a.apk", "split_config.xhdpi.apk"]);
    }

    #[test]
    fn no_processor_splits_keeps_all() {
        let kept = for_this_tv(vec![part("base.apk"), part("split_config.en.apk")], "arm64-v8a");
        assert_eq!(kept.len(), 2);
    }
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
