# InkBot 线路发现（可选）

这是本仓库内独立的服务端插件，不随客户端安装，也不属于 [四个配套插件](../../docs/extensions.md) 的发布包。需要支持 `ctx.register_rpc` 和会话授权的 Hermes 网关；按 Hermes 1.0.8 核对。只在允许所有具备 `session:control` 权限的已认证客户端获知监听地址时启用。

## 可信双线路（可选）

单地址部署不需要配置此项。仅当两个入口都由同一管理员控制、使用有效 TLS 证书、指向同一个已认证网关且允许共享登录时，才在服务端进程环境指定 `INKBOT_ROUTES_TRUSTED_LAN=https://lan.example.com`（局域网 DNS 指向本地反代，也可用证书覆盖的 RFC1918 IPv4 地址）与 `INKBOT_ROUTES_TRUSTED_REMOTE=https://gateway.example.com`。后者必须与运行中的 `webapp.public_url` 一致。不要填共享托管或第三方入口。手机无须录入第二个地址。

满足上述条件时返回两个 HTTPS 源以及 `trusted_routes: true`。客户端还要求当前地址匹配、一次性票据跨入口握手和同一运行实例验证。否则不自动委派登录。普通 HTTP 监听地址只是一条提示，不会自动接收 HTTPS 会话。既不提供穿透，也不替内网签发证书。

## 协议

逻辑名 `inkbot.routes.discover`，**线上方法名 `plugin.inkbot-routes.discover`**。Hermes 的 `hermes_cli/plugin_rpc.py` 强制命名空间，裸名不可注册。客户端应通过原有已认证 RPC 连接调用，传 `{}`，不传会话标识。`gateway/session_plugin_rpc.py` 在执行前检查权限。没有 HTTP 旁路或额外工具。

```json
{"version":1,"lan_url":"http://192.168.44.23:8080","remote_url":"https://gateway.example.com"}
```

这是候选入口，不是连通性或身份保证。仅当当前进程正在提供启用认证的 Webapp 时才返回地址。读取 `gateway.run_api._ACTIVE_RUNNER` 和 `gateway/run_runtime_listener.py` 所用的运行态；私有接口不兼容、未就绪或不确定时省略相应字段。未安装或不支持时按方法不存在处理，保留原连接。

- LAN 只取实际 HTTP 监听端口和 RFC1918 IPv4 地址。绑定 `0.0.0.0` 时用可选的 `psutil` 读取本机启用接口，只有唯一候选时才返回；不探测网络。接口可能属于虚拟网络。
- 远程只使用当前 Webapp 挂载的 `listener_public_url`（来自 `webapp.public_url`），限 HTTPS 根地址，不使用独立 Dashboard 的配置。不读取请求 Host、转发头、令牌或猜测公网映射。路径前缀、用户信息、查询、片段和非公网 IP 不返回。
- **发现不代表授权。** 原连接必须已可信；普通提示不允许转发票据或登录态。仅显式授权的双 HTTPS 配置允许客户端向第二入口提交一次性 WebSocket 票据，确认同一运行实例后共享 Secure、HttpOnly 的 Hermes 会话 Cookie（含续期 Cookie）。这等于信任两个入口的运营方。绑定仅在客户端运行期间生效，重启客户端需从原地址重新发现；撤销配置后应重启网关和客户端。插件不签发凭据。

## 部署与检查

在仓库根目录检查源码。只在管理员明确选择的目标档案中操作，先将 `HERMES_HOME` 指向该档案；下列安装步骤拒绝覆盖已有目录。按该网关正常维护流程重启使变更生效。禁用用 `hermes plugins disable inkbot-routes` 后重启。

```sh
python3 -B -m unittest discover -s gateway-plugins/tests -v
hermes plugins doctor "$PWD/gateway-plugins/inkbot-routes" --ci
hermes plugins validate "$PWD/gateway-plugins/inkbot-routes" --json
```

授权集成测试需要在能导入 Hermes 的 Python 环境、临时 HOME 与 HERMES_HOME 下运行，普通 Python 会跳过该项。

```sh
src="$PWD/gateway-plugins/inkbot-routes"
dst="${HERMES_HOME:?select a profile}/plugins/inkbot-routes"
mkdir -p "$HERMES_HOME/plugins" && mkdir "$dst" &&
  cp "$src/__init__.py" "$src/plugin.yaml" "$dst/" &&
  hermes plugins enable inkbot-routes
```
