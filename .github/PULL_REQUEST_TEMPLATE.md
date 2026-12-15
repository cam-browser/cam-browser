## What does this change?

## How did you test it?
<!-- macOS version, Mac, AI provider used if relevant -->

## Checklist
- [ ] `./build.sh` builds without errors
- [ ] Idle CPU stays near 0 % (`ps -o %cpu= -p <pid>`)
- [ ] No new network calls the user didn't ask for; page text stays untrusted in AI prompts
- [ ] The password vault stays unreachable from the agent control port
