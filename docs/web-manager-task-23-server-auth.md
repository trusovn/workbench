# Task 23 — Implement Startup-Token Authentication

## Depends on

Task 22 provides the WEBrick request/lifecycle seam.

## What to do

1. Generate a cryptographically random startup token and print one tokenized
   loopback URL without logging or persisting the token elsewhere.
2. Exchange the token using constant-time comparison for an opaque session
   cookie marked `HttpOnly` and `SameSite=Strict`.
3. Redirect successful exchange to a token-free URL and require the session on
   protected requests.
4. Reject invalid/reused token exchange and unauthenticated access without
   leaking token values.

Do not add API route behavior or Origin/content-type policy yet.

## How to verify

```bash
ruby -Itest test/server_auth_test.rb
make verify
```

## What success looks like

- Token exchange, cookie attributes, redirect, rejection, and protected access
  are automated.
- Clean URLs and logs contain no startup token.
- Restart creates a new auth/session boundary.
