# Pressure API v1

Backend: https://pressure-api.yhub.net. YHub site 13661, managed database 274. API is JSON only, no marketing UI. Deployed and exercised 2026-10-04. `GET /index.php?action=health` returns the current rule/classification versions and server Unix milliseconds.

## Authentication and participation

Use YHub managed app authentication: `POST /api/auth/register` with email/password/name, `POST /api/auth/login` with email/password, `GET /api/auth/me`, `POST /api/auth/logout`. A successful login returns `token` and `user`; logout returns 204. Subsequent Pressure calls use `Authorization: Bearer <user session>`. The macOS client stores session, installation UUID, consent and recovery code in Keychain. No owner or database token is included in the app.

| Route | Request / response |
| --- | --- |
| POST `index.php?action=join` | `nickname`, `device` UUID, `hardware: {ramBytes, chip}`. Returns server-derived `category`, `joinedAt`, `serverTime`, and a recovery code on first creation. Existing device ownership and hardware must match. |
| POST `index.php?action=submit` | `id` UUID, `device`, integer `start`, `end`, `load`, `idle` in milliseconds, `ruleVersion:1`, `policyVersion:2`, `classificationVersion:1`. Returns `accepted`, `duplicate`, `serverTime`. |
| GET `index.php?action=board&device=UUID&track=load&period=current` | `track` is load/idle; period current/previous. Returns `season` UTC Unix ms, category, rows with rank/nickname/milliseconds/own, own row even outside the first 100, and serverTime. Zero-time devices are not ranked. |
| POST `index.php?action=leave` | Empty object. Deletes all this account's ranking devices and profile. Local awards remain. The managed sign-in account is retained for future login. Retry while offline does not resume sending. |
| POST `index.php?action=recover` | After signing into a new app account without participation, submit `recoveryCode`. Transfers the ranking profile and devices to the new account and rotates the code. Old sessions lose access to transferred records. |
| POST `index.php?action=recovery-code` | Authenticated participant creates a replacement recovery code. Save it privately. The server stores only its SHA-256 hash. |

Passwords are managed by YHub. There is no managed email-reset endpoint in the verified contract. Ordinary access recovery is email/password sign-in. Loss of that access uses the saved recovery code and a new managed account with a different email. Losing both credentials and recovery code does not grant access based on an unverifiable claim.

## Counting and limits

Only post-join intervals are accepted, maximum 900000 ms per packet, maximum 48 hours old. A packet cannot cross Monday 00:00 UTC; the client splits it. Load plus idle cannot exceed its duration. The client derives UTC from a server anchor and monotonic uptime, reanchors after sleep/restart and hourly, and never imports lifetime achievement totals. The queue and current draft are atomically persisted. Interrupted responses resend the same immutable packet UUID/body. Maximum 512 receipts per device in the 48-hour window, minimum five seconds between new accepted writes, maximum five devices per profile, maximum request body 4096 bytes. The normal client batches up to 15 minutes and sends at most one queued packet per minute.

RAM bands: <=16 GiB, >16–48 GiB, >48 GiB. Chip classes: Apple M1–M5 base, Apple Pro, Apple Max/Ultra, Intel. Unknown hardware is rejected. Category version 1 has at most 12 groups. Devices never combine their times. Equal integer milliseconds have equal competition rank; UUID provides stable display order only.

The server reads and writes private `profiles` and `devices` entities through official YHub PHP SDK 0.2.0. Each device row contains totals and a bounded deduplication ledger, written together in one managed API PATCH. A site-local nonblocking `flock` serializes Pressure requests before any same-site SDK request. This was necessary to avoid PHP worker saturation under parallel self-requests and was verified live with concurrent duplicates. A crash after PATCH is safe: the next request sees the receipt already committed. Direct app-user CRUD on these entities is forbidden.

This deployment assumes YHub's current single PHP runtime filesystem per site. Do not scale it across independent runtime hosts without replacing the lock with a platform-wide transaction/compare-and-swap contract. Database scans are bounded to 10000 rows and boards to 100 entries plus the user's own row. This is a small meme leaderboard, not a high-write service. YHub quotas can return 429 before Pressure's own limits; retry later without changing packet ID. Client measurements and hardware can be forged. There are no prizes or privileged anti-cheat.

Current/previous season totals are served. Old totals and receipts are pruned one changed device row per authenticated request, so dormant data can remain until later traffic. Platform backups follow YHub retention; this API does not promise immediate purge from backups. A participant can explicitly delete the live ranking profile/results. Auth email is never returned in a board.

Moderation: in the site's managed database, set a device payload's `excluded` to true to exclude its results, or a profile payload's `blocked` to true to hide the profile/nickname. Only the site administrator can access these tables. Excluded users can still delete participation. The app shows the exclusion separately from network errors.

Errors: 401 session required, 403 ownership/exclusion/non-participation, 409 duplicate-body conflict/overlap/hardware change, 413 request too large, 422 invalid interval/version/hardware/input, 429 busy/rate limit, 503 platform unavailable. Error bodies contain a short `error` code, never a secret or database exception.

## Operations and evidence

`scripts/yhub-admin.py` loads secrets only from environment supplied by the caller. Source `~/.yhub/.env` if needed, without printing it. Commands: `status`, `schema`, `deploy`; `create` and `token` are one-time provisioning operations, not update steps. The ignored `build/pressure-work/site.json` and `server-token.json` are this workstation's provisioning state. The PHP deployment injects `config.php` server-side; it is never checked in or bundled in Pressure. `backend/vendor/yhub.php` is the official single-file SDK; its MIT license is included.

`php backend/rules-test.php` checks season and offline boundaries deterministically. `scripts/test-yhub.py` and `scripts/test-yhub-lifecycle.py` use explicit fake accounts and controlled short intervals; they do not read the user's achievements. These scripts mutate this test backend and require cleanup after running. No test result is kept as a user's real ranking.

Test auth cleanup requires temporary maintenance because verified managed auth exposes no account-deletion API. `scripts/cleanup-yhub-test-users.php` accepts the server token and an exact bounded list of `pressure-test-UUID@example.invalid` addresses. It deletes those test identities/tokens from the existing managed database. This temporary maintenance path uses YHub internal runtime storage, not a second database, and must be rechecked before reuse. Deploy it only with `deploy --test-cleanup`, call it, then immediately `deploy` without that flag and verify `/cleanup.php` is 404. It is absent from the delivered live release.

## Локальная доработка после ревью, 2026-10-04

Серверное окно по-прежнему 48 часов от начала пакета. Клиент сохраняет прежний временной якорь при неуспешном часовом обновлении, записывает только подтверждённые наблюдаемые интервалы в пределах 48 часов жизни якоря и повторяет неизменные пакеты после восстановления сети. После сна/перезапуска нужен новый ответ времени сервера. Эти изменения не требуют нового API или схемы. PHP в этой доработке только отформатирован, live deployment/config/data не менялись. Повторные реальные серверные тесты и создание аккаунтов запрещены текущим поручением; исторические live-доказательства выше относятся к прежней версии.
