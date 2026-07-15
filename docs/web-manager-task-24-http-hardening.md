# Task 24 — Harden HTTP Requests and Static Serving

## Depends on

Task 23 supplies authenticated requests.

## What to do

1. Validate the exact loopback Host header.
2. Set `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, the planned
   restrictive CSP, and no permissive CORS headers.
3. For future mutations, enforce exact Origin, JSON content type, and bounded
   request bodies through a tested shared request guard.
4. Serve static files only through an explicit allowlist and as fixed content
   types; never interpret source/process text as HTML.
5. Return stable structured errors for request-policy failures.

Do not implement manager JSON routes in this task.

## How to verify

```bash
ruby -Itest test/http_hardening_test.rb
make verify
```

## What success looks like

- Host, headers, Origin, content type, body limit, CORS absence, and allowlist
  behavior have focused tests.
- Traversal/static-path tricks cannot read arbitrary files.
- Security failures perform no domain mutation.
