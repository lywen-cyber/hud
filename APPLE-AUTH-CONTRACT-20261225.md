# Apple 登录服务端契约：POST /v1/auth/apple（2026-12-25）

App 侧已实现（`HUDLite/AppleAccount.swift`，主线 `apple-auth` 分支），服务端待管 Worker 的 AI 实现。登录是可选的：服务端没接好之前，App 照常能用，登录只存在本机。

## 1. 接口

```
POST {Worker 地址}/v1/auth/apple
Content-Type: application/json
```

请求（App 只发这个，不多发名字、邮箱）：

```json
{ "identityToken": "<Apple 给的 JWT，约 10 分钟有效>" }
```

成功（200）：

```json
{
  "sessionToken": "<服务端发的短期凭证>",
  "expiresAt": "2027-01-01T00:00:00Z",
  "expiresIn": 604800
}
```

`expiresAt`（ISO8601）和 `expiresIn`（秒）二选一，服务端给哪个都行；App 两个都认。

失败：

| 状态码 | 含义 | App 的处理 |
|---|---|---|
| 400 | 请求缺 identityToken 或格式不对 | 显示“登录没完成，请再试一次” |
| 401 | Apple 没认出这个 identityToken | 显示“Apple 没认出这次登录，请重新登录一次” |
| 404 | 服务端还没接这个接口 | 显示“登录服务还没接好，稍后再试。现在不登录也能正常用。”；Apple 登录本身照常成立，云端凭证以后再换 |
| 500 | 服务端出错 | 显示“登录服务返回了看不懂的内容，请稍后再试” |

## 2. 服务端要做的事

1. **验 identityToken**：拿 Apple 的公钥（`https://appleid.apple.com/auth/keys`，JWKS）验签名；核对 `iss` = `https://appleid.apple.com`，`aud` = `com.hudlite.app`，`exp` 没过期。验不过返回 401。
2. **认人**：用 token 里的 `sub` 当用户 ID（同一 Apple ID + 同一 team 下不变）。不要用邮箱当主键：用户可能用中转邮箱，也可能换邮箱。
3. **发短期凭证**：`sessionToken` 用随机串或 JWT，建议有效期 7 天；过期后 App 会让用户重新走一次 Apple 登录拿新的 identityToken 再换（Apple 没有静默刷新的办法）。
4. **按人分数据**：记忆、信号这些云端数据按 `sub` 分开存，之前共用一把钥匙、所有人一份的局面到此结束。`sub` 不要打进日志。
5. **日志**：登录成功的日志只记时间 + `sub` 的哈希，不记 identityToken、sessionToken、邮箱。

## 3. App 侧已经定好的行为

- Sign in with Apple 要 `.fullName` 和 `.email` 两个 scope；名字和邮箱只有首次登录时 Apple 才给，App 存本机显示用，不发给服务端。
- 中转邮箱（`…@privaterelay.appleid.com`）直接显示，卡片上写明是中转邮箱。
- 换了 Apple ID 登录，旧账号（名字、邮箱、云端凭证）全部清掉当新账号。
- App 打开时核对一次 Apple 的授权状态：在系统设置里撤了授权，本机账号清掉。
- 退出登录只清本机 Keychain；Apple 那边的授权撤销以后再做（需要服务端拿 client_secret 调 Apple 的接口，不在这次做）。
- `sessionToken` 过期后，App 不自动重发请求：下次打开 AI 与同步页时提示重新登录。

## 4. 上线前要核对的

- [ ] App ID（`com.hudlite.app`）在开发者后台开了 Sign in with Apple，否则真机上登录会直接报错。
- [ ] 接口上线后，用真机走一遍：登录 → 云端凭证换到 → 退出再登 → 换 Apple ID 登录旧账号被清掉。
- [ ] 换钥匙的清单（`~/workspace/WORKER-TOKEN-ROTATION-20261225.md`）和这份契约一起走：新凭证体系上线后，App 里内置的共享钥匙才能退掉。
- [ ] 下一步（另派活）：把 `ChatWorkerClient.swift` 的聊天凭证接线换成这里的 `sessionToken`，不要两套凭证并存。
