# Task 22 — Add the Manager Command and WEBrick Skeleton

## Depends on

Tasks 01–21 complete the transport-independent manager behavior.

## What to do

1. Add `lib/workbench/server.rb` with the smallest WEBrick lifecycle skeleton.
2. Add thin `work manager` and `make manager` entry points while preserving all
   legacy command behavior.
3. Require WEBrick explicitly and fail clearly with the documented installation
   command when unavailable; do not add Bundler or install anything.
4. Configure production binding only to `127.0.0.1:7331`, fail clearly when the
   port is occupied, and exit cleanly on Ctrl+C.
5. Keep routing limited to a simple health/not-found seam for later tasks.

Do not add token auth, API routes, or client assets yet.

## How to verify

```bash
ruby -Itest test/server_lifecycle_test.rb
make verify
```

## What success looks like

- Command parsing and WEBrick availability/port/shutdown behavior are tested.
- Production configuration is loopback-only.
- No dependency or server remains running after tests.
