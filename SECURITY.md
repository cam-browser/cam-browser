# Security policy

## Supported versions

Only the latest release of Cam gets security fixes.

## Reporting a vulnerability

Please **don't** open a public issue. Use GitHub's private reporting instead:
**Security → Report a vulnerability** on this repository.

Include what you found, how to reproduce it (macOS version, Cam version, steps or a test page)
and the impact you expect. You'll get a first answer within **7 days**. Once a fix is released
you're welcome to publish your findings; tell us if you'd like to be credited.

## Areas we care most about

- Anything that lets a web page, another app or an AI agent read saved passwords.
- The local agent-control port (should be unreachable from web pages and without the token).
- Address-bar spoofing, certificate warnings, downloads without quarantine.
- Prompt injection that makes Spark act on your behalf (it should only ever show text).
- Extensions getting access they weren't granted, or running in private tabs.
