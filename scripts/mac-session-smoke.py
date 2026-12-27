#!/usr/bin/env python3
"""Smoke-test a locally signed Catalyst Debug app without starting its UI or opening the user's vault.

Usage: python3 scripts/mac-session-smoke.py <DerivedData directory> <InkBot.app or local zip>
Requires the matching unstripped Debug build products. Compiles only the short test runner.
"""
import argparse
import base64
import hashlib
from collections import Counter
from urllib.parse import parse_qs, urlsplit
import http.server
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import threading
import uuid

CHECK = r'''
import Foundation
@testable import InkBot

@main
struct Smoke {
    enum Issue: Error { case isolation, mode, rejected, login, cookie, restore, ticket, update, signOut }

    @MainActor static func ready(_ service: SignInService, _ account: GatewayAccount) async throws -> LiveGatewayClient {
        guard let client = service.client(for: account) as? LiveGatewayClient else { throw Issue.ticket }
        let until = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < until {
            if client.state == .ready, client.latestReady?["replay_epoch"]?.string == "smoke" { return client }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw Issue.ticket
    }

    @MainActor static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let port = UInt16(args[1]), port > 1024,
              let identity = Bundle.main.bundleIdentifier, identity.hasPrefix("org.example.InkBotSmoke."),
              AccountVault.app.service == identity + ".vault" else { throw Issue.isolation }
        let address = "http://127.0.0.1:\(port)"
        let vault = AccountVault.app
        guard vault.signedOutKey == identity + ".mark" else { throw Issue.isolation }
        guard vault.isSessionOnly else { throw Issue.mode }
        UserDefaults.standard.set(true, forKey: vault.signedOutKey)
        defer { UserDefaults.standard.removeObject(forKey: vault.signedOutKey) }
        let service = SignInService(store: AccountStore(vault: vault))
        guard await service.restoreState() == .signedOut(prefill: nil) else { throw Issue.isolation }
        if args[2] == "restart" { return }

        do {
            _ = try await service.signInWithPassword(address: address, username: "declined", password: UUID().uuidString)
            throw Issue.rejected
        } catch GatewayFailure.authRejected {}
        guard service.currentAccount == nil, vault.peek() == nil else { throw Issue.rejected }

        let account = try await service.signInWithPassword(address: address, username: "tester", password: UUID().uuidString)
        guard service.currentAccount == account, service.savedAccounts.count == 1 else { throw Issue.login }
        guard let record = vault.peek(), record.hasSession, let cookies = record.cookies, cookies.count == 1,
              cookies[0].name == "hermes_session_at" else { throw Issue.cookie }
        _ = try await ready(service, account)
        let other = AccountVault(service: vault.service, account: "second", signedOutKey: identity + ".other")
        guard other.peek() == nil else { throw Issue.isolation }
        let copy = AccountVault(service: vault.service, account: vault.account, signedOutKey: vault.signedOutKey)
        let restored = SignInService(store: AccountStore(vault: copy))
        guard await restored.restoreState() == .signedIn(account) else { throw Issue.restore }
        let recoveredClient = try await ready(restored, account)
        recoveredClient.shutdown()
        var secondary = record
        secondary.username = "second"
        secondary.cookies?[0].value = UUID().uuidString
        try copy.save(secondary)
        guard vault.peek()?.key == secondary.key, vault.peek()?.cookies != cookies,
              try vault.select(record.key), copy.peek()?.key == record.key, copy.peek()?.cookies == cookies,
              try copy.remove(secondary.key)?.key == secondary.key,
              vault.peek(secondary.key) == nil, vault.peek()?.key == record.key else { throw Issue.isolation }

        var updated = cookies
        updated[0].value = UUID().uuidString
        guard copy.swapCookies(record.key, expected: cookies, new: updated),
              vault.peek()?.cookies == updated, !copy.swapCookies(record.key, expected: cookies, new: cookies),
              copy.swapCookies(record.key, expected: updated, new: cookies) else { throw Issue.update }
        guard service.signOut() == nil, vault.peek() == nil, await restored.restoreState() == .signedOut(prefill: nil)
              else { throw Issue.signOut }
        // A second login is deliberately left active when this runner exits.
        let active = try await service.signInWithPassword(address: address, username: "tester", password: UUID().uuidString)
        _ = try await ready(service, active)
        guard vault.peek()?.hasSession == true else { throw Issue.login }
        guard UserDefaults.standard.bool(forKey: vault.signedOutKey) else { throw Issue.isolation }
    }

    @MainActor static func main() async {
        do {
            try await run()
            print("PASS", CommandLine.arguments[2])
        } catch {
            if let reason = error as? GatewayFailure { print("Gateway error", reason.code) }
            else if let issue = error as? Issue { print("Failed", issue) }
            else { print("Unexpected failure", type(of: error)) }
            exit(1)
        }
    }
}
'''


class Fixture(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def respond(self, code, data, cookie=None):
        self.server.calls.append((self.command, urlsplit(self.path).path, code))
        self.close_connection = True
        body = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Connection", "close")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if cookie:
            self.send_header("Set-Cookie", cookie + "; Path=/; Max-Age=3600; HttpOnly; SameSite=Lax")
        self.end_headers()
        self.wfile.write(body)

    def websocket(self):
        params = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
        key = self.headers.get("Sec-WebSocket-Key", "")
        if (set(params) != {"profile", "ticket"} or params["profile"] != ["default"]
                or len(params["ticket"]) != 1 or not key or self.headers.get("Sec-WebSocket-Version") != "13"
                or self.headers.get("Upgrade", "").lower() != "websocket"
                or "upgrade" not in self.headers.get("Connection", "").lower()):
            return self.respond(400, {"detail": "Invalid upgrade"})
        owner = self.server.tickets.pop(params["ticket"][0], None)
        if owner not in self.server.sessions or self.headers.get("Cookie", owner) != owner:
            return self.respond(401, {"detail": "Unauthorized"})
        accept = hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(accept).decode())
        self.end_headers()
        self.server.calls.append(("GET", "/api/ws", 101))
        ready = b'{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","session_id":"","payload":{"replay_epoch":"smoke"}}}'
        self.wfile.write(bytes([0x81, len(ready)]) + ready)
        self.close_connection = True
        self.connection.settimeout(8)
        try:
            while self.connection.recv(8192):
                pass
        except (ConnectionError, TimeoutError):
            pass

    def handle_call(self):
        route = self.command, self.path
        if self.command == "GET" and urlsplit(self.path).path == "/api/ws":
            return self.websocket()
        if route == ("GET", "/api/auth/providers"):
            return self.respond(200, {"providers": [{"name": "basic", "supports_password": True}]})
        if route == ("POST", "/auth/password-login"):
            data = json.loads(self.rfile.read(min(2048, int(self.headers.get("Content-Length", 0)))))
            if data.get("username") == "tester" and data.get("provider") == "basic" and data.get("password"):
                session = "hermes_session_at=" + uuid.uuid4().hex
                self.server.sessions.add(session)
                return self.respond(200, {"ok": True}, session)
            return self.respond(401, {"detail": "Unauthorized"})
        session = self.headers.get("Cookie")
        if session in self.server.sessions:
            if route == ("GET", "/api/auth/me"):
                return self.respond(200, {"user_id": "tester", "provider": "basic"})
            if route == ("POST", "/api/auth/ws-ticket"):
                ticket = uuid.uuid4().hex
                self.server.tickets[ticket] = session
                return self.respond(200, {"ticket": ticket})
            if route == ("POST", "/auth/logout"):
                self.server.sessions.remove(session)
                return self.respond(200, {"ok": True})
        self.respond(401, {"detail": "Unauthorized"})

    do_POST = do_GET = handle_call


def output(*command):
    return subprocess.check_output(command, stderr=subprocess.PIPE)


def build(dd, package, work):
    if package.suffix == ".zip":
        subprocess.run(["/usr/bin/ditto", "-x", "-k", package, work], check=True)
        package = work / "InkBot.app"
    src = package / "Contents"
    ent = plistlib.loads(output("/usr/bin/codesign", "-d", "--entitlements", ":-", package))
    if not ent.get("com.apple.security.app-sandbox") or not ent.get("com.apple.security.network.client") or any(
        key in ent for key in ("keychain-access-groups", "com.apple.security.application-groups", "com.apple.application-identifier")
    ):
        raise SystemExit("Use only the local, sandboxed Catalyst build without a provisioning profile.")
    info = plistlib.loads((src / "Info.plist").read_bytes())
    identity = "org.example.InkBotSmoke." + uuid.uuid4().hex
    app = work / "SessionSmoke.app"
    contents = app / "Contents"
    binaries = contents / "MacOS"
    binaries.mkdir(parents=True)
    # An independent app identifier keeps UserDefaults, the container, and vault identity separate.
    metadata = {k: v for k, v in info.items() if k.startswith(("DT", "LSMinimum", "NSAppTransportSecurity", "CFBundleSupportedPlatforms"))}
    metadata.update(CFBundleIdentifier=identity, CFBundleExecutable="SessionSmoke", CFBundleName="SessionSmoke",
                    CFBundlePackageType="APPL", CFBundleVersion="1", CFBundleShortVersionString="1",
                    InkBotAppGroup="", InkBotKeychainService=identity + ".vault", InkBotSignedOutKey=identity + ".mark")
    (contents / "Info.plist").write_bytes(plistlib.dumps(metadata))
    dylib = binaries / "InkBot.debug.dylib"
    shutil.copy2(src / "MacOS" / dylib.name, dylib)
    shutil.copytree(src / "Frameworks", contents / "Frameworks", symlinks=True)
    probe = work / "SessionSmoke.swift"
    probe.write_text(CHECK)
    products = dd / "Build/Products/Debug-maccatalyst"
    checkouts = dd / "SourcePackages/checkouts"
    sdk = Path(output("xcrun", "--sdk", "macosx", "--show-sdk-path").decode().strip())
    support = sdk / "System/iOSSupport"
    flags = ["-sdk", sdk, "-target", "arm64-apple-ios26.0-macabi", "-swift-version", "6",
             "-I", products, "-F", products, "-Fsystem", support / "System/Library/Frameworks",
             "-L", support / "usr/lib", "-Xcc", "-isystem", "-Xcc", support / "usr/include",
             "-Xlinker", "-rpath", "-Xlinker", "@executable_path",
             "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]
    for project in ("swift-cmark", "swift-markdown", "FluidAudio", "swift-atomics", "swift-nio"):
        for module in sorted((checkouts / project).glob("*/**/include/module.modulemap")):
            flags += ["-Xcc", "-fmodule-map-file=" + str(module), "-Xcc", "-I" + str(module.parent)]
    binary = binaries / "SessionSmoke"
    subprocess.run(["nice", "-n", "15", "xcrun", "swiftc", "-j", "1", "-parse-as-library",
                    *flags, probe, dylib, "-o", binary], check=True)
    profile = work / "entitlements.plist"
    profile.write_bytes(plistlib.dumps(ent))
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--entitlements", profile, app], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    return binary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("derived", type=Path)
    parser.add_argument("package", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="inkbot-session-") as tmp:
        binary = build(args.derived.resolve(), args.package.resolve(), Path(tmp))
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
            server.calls = []
            server.sessions = set()
            server.tickets = {}
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                for mode in ("login", "restart"):
                    # Launch Services registers this Catalyst process with RunningBoard for WebSocket I/O.
                    report = Path(tmp) / (mode + ".txt")
                    report.touch()
                    subprocess.run(["/usr/bin/open", "-n", "-W", "-g", "-j", "--stdout", report,
                                    binary.parents[2], "--args", str(server.server_port), mode],
                                   check=True, timeout=25)
                    lines = report.read_text().splitlines()
                    print(*lines, sep="\n")
                    if "PASS " + mode not in lines:
                        raise SystemExit("Smoke runner failed: " + mode)
            finally:
                server.shutdown()
                worker.join()
                print("Loopback:", server.calls)
            expected = Counter({
                ("GET", "/api/auth/providers", 200): 3,
                ("POST", "/auth/password-login", 401): 1,
                ("POST", "/auth/password-login", 200): 2,
                ("GET", "/api/auth/me", 200): 2,
                ("POST", "/api/auth/ws-ticket", 200): 3,
                ("GET", "/api/ws", 101): 3,
                ("POST", "/auth/logout", 200): 1,
            })
            if Counter(server.calls) != expected or server.tickets or len(server.sessions) != 1:
                raise SystemExit("Unexpected request sequence")
            print("PASS Catalyst ad hoc sign-in, WebSocket ready, account switching, recovery, "
                  "cookie rotation, sign-out and non-persistence")


if __name__ == "__main__":
    main()
