# Dual gateway UI fixture

Run only on a new disposable iOS simulator, with a test-generated account. All listeners bind loopback. The HTTPS entrance rejects a LAN cookie and only accepts its own Secure cookies. The LAN listener and existing LAN sockets go away on POST /away and return on POST /home at port 9944.

From the repository root, set SIM to the disposable simulator UDID. Use Python 3.10+ and OpenSSL 3. Never install the test root certificate on the host or a personal device.

```bash
set -eu
umask 077
h="$PWD/scripts/fixtures/dual-gateway"
cert=$(bash "$h/make-local-certs.sh")
xcrun simctl bootstatus "$SIM" -b
xcrun simctl keychain "$SIM" add-root-cert "$cert/ca.crt"
python3 -B "$h/basic.py" --port 9980 --control-port 9981 --credentials "$cert/test.json" --hermes-cookies &
backend=$!
trap 'kill "$backend" ${lan:-} ${tls:-} 2>/dev/null || true; rm -f "$cert/server.key" "$cert/test.json" "$cert/credentials.json"' EXIT
python3 -B "$h/away.py" &
lan=$!
python3 -B "$h/serve.py" --cert-dir "$cert" &
tls=$!
for i in {1..50}; do test -s "$cert/test.json" && break; sleep .2; done
python3 - "$cert/test.json" "$cert/credentials.json" <<'PY'
import json, pathlib, sys
account = json.loads(pathlib.Path(sys.argv[1]).read_text())
account['url'] = 'http://127.0.0.1:9942'
pathlib.Path(sys.argv[2]).write_text(json.dumps(account))
PY
export TEST_RUNNER_INKBOT_AWAY_TEST=1 TEST_RUNNER_HQN_UI_OFFLINE=1
export TEST_RUNNER_HQN_UI_CREDENTIALS="$cert/credentials.json"
export TEST_RUNNER_HQN_OFFLINE_CONTROL=http://127.0.0.1:9981
xcodebuild -project InkBot.xcodeproj -scheme InkBotUI -destination "platform=iOS Simulator,id=$SIM" \
  -jobs 2 -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN \
  -only-testing:InkBotUITests/OfflineEndToEndTests/testExternalGatewayLoginWhileAway test
```

After the test, exit the dedicated shell, delete the disposable simulator and remove the generated temporary directory. Check the TLS relay output for a successful ticket and WebSocket upgrade with `bare_seen False`.
