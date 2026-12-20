// mll-sign: signing tool for Music Library Live page updates.
//
//   mll-sign keygen                                  make the signing key (once); prints the public key
//   mll-sign pubkey                                  print the public key of the existing signing key
//   mll-sign sign <page.html> <version> <minShell> <out.json>
//   mll-sign verify <page.json> <public-key-base64>
//
// The private key lives at ~/.config/music-library-live/signing-key (or $MLL_SIGNING_KEY).
// It never goes into the repo. Lose it and you'll need to make a new key and reinstall
// the app by hand on every Mac, since installed apps only trust the old public key.
import CryptoKit
import Foundation

func die(_ s: String) -> Never {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    exit(1)
}

let args = CommandLine.arguments
let keyPath = ProcessInfo.processInfo.environment["MLL_SIGNING_KEY"]
    ?? (NSHomeDirectory() + "/.config/music-library-live/signing-key")

func message(_ v: Int, _ minShell: Int, _ html: String) -> Data {
    Data("music-library-live page v\(v) shell \(minShell)\n".utf8) + Data(html.utf8)
}

func loadKey() -> Curve25519.Signing.PrivateKey {
    guard let s = try? String(contentsOfFile: keyPath, encoding: .utf8),
          let d = Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)),
          let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d)
    else { die("No signing key at \(keyPath). Run: mll-sign keygen") }
    return k
}

switch args.count > 1 ? args[1] : "" {
case "keygen":
    if FileManager.default.fileExists(atPath: keyPath) { die("A signing key already exists at \(keyPath); not replacing it.") }
    let dir = (keyPath as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let k = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: keyPath, contents: k.rawRepresentation.base64EncodedData(),
                                         attributes: [.posixPermissions: 0o600]) else { die("Couldn't write \(keyPath)") }
    print(k.publicKey.rawRepresentation.base64EncodedString())

case "pubkey":
    print(loadKey().publicKey.rawRepresentation.base64EncodedString())

case "sign":
    guard args.count == 6, let v = Int(args[3]), let ms = Int(args[4]) else {
        die("usage: mll-sign sign <page.html> <version> <minShell> <out.json>")
    }
    guard let html = try? String(contentsOfFile: args[2], encoding: .utf8) else { die("Can't read \(args[2])") }
    let key = loadKey()
    guard let sig = try? key.signature(for: message(v, ms, html)) else { die("Signing failed") }
    let obj: [String: Any] = ["version": v, "minShell": ms, "html": html, "signature": sig.base64EncodedString(),
                              "signedAt": ISO8601DateFormatter().string(from: Date())]
    guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { die("JSON failed") }
    do { try out.write(to: URL(fileURLWithPath: args[5])) } catch { die("Can't write \(args[5])") }
    print("Signed page version \(v) (needs app shell \(ms)) -> \(args[5])")

case "verify":
    guard args.count == 4 else { die("usage: mll-sign verify <page.json> <public-key-base64>") }
    guard let data = FileManager.default.contents(atPath: args[2]),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let v = (j["version"] as? NSNumber)?.intValue, let html = j["html"] as? String,
          let sig = j["signature"] as? String, let sd = Data(base64Encoded: sig),
          let kd = Data(base64Encoded: args[3]),
          let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: kd) else { die("Unreadable page.json or key") }
    let ms = (j["minShell"] as? NSNumber)?.intValue ?? 0
    guard pub.isValidSignature(sd, for: message(v, ms, html)) else { die("BAD signature for page version \(v)") }
    print("OK: page version \(v) is signed by this key")

default:
    die("usage: mll-sign keygen | pubkey | sign <page.html> <version> <minShell> <out.json> | verify <page.json> <pubkey>")
}
