# VibeDiff in a browser

A web page, served by the VibeDiff that runs on the user's Mac and reached through a server the user rents: chat with the same Claude Code sessions, terminals, changes, commit and push. It takes the place of the iPhone app that was designed on 2026-12-25 and never built, and keeps the look of its pictures.

"(call)" marks a choice made here, open to correction.

## Decided by the user

- A web page, no app to install. Their own server in between, no service of a third party.
- Login with a user name, a password and a code from an authenticator app.
- Terminals too, so that `ssh` works from there. It has to work while the Mac is locked.

## Approaches

1. **The server ends the encryption** (a reverse proxy there). Least work on the Mac, but whoever takes over the server reads the password and everything after it.
2. **The Mac ends the encryption; the server only passes bytes on.** Chosen. The certificate's key never leaves the Mac, and the server needs no program besides `sshd` and systemd.
3. **A VPN of the user's own (WireGuard).** Safest, but every device needs a program. It can be put in front later without a change here.

## The way of a request

    browser  --TLS-->  server :443  --ssh -R-->  Caddy on the Mac  -->  VibeDiff on 127.0.0.1

- VibeDiff keeps an `ssh -N -R` to the server open and starts it again when it ends. It uses a key of its own, which the server lets do nothing but listen on `127.0.0.1:8443`.
- On the server `systemd-socket-proxyd` passes port 443 to that one.
- Caddy, which the user installs with Homebrew, gets the certificate from Let's Encrypt (by TLS-ALPN, so port 443 is enough) and passes requests to VibeDiff.
- VibeDiff listens on 127.0.0.1 only. A request whose `Host` is not the chosen name is refused; so is one with another `Origin` that changes something or opens a WebSocket.

What stays: who controls the server or the domain can get a certificate of their own and show a false login page.

## Login

- The password is kept as PBKDF2-SHA256 with 600,000 rounds, in the settings. The secret of the codes is in the keychain.
- Name, password and code are checked together, with one message for all that can be wrong. A code works once.
- Every request comes from 127.0.0.1, so attempts cannot be counted by address. After five wrong ones everybody waits, from one minute up to fifteen. A browser that has logged in before is counted by itself, so that nobody can lock the user out (call).
- A session is a random 256-bit token in a `__Host-` cookie, `HttpOnly`, `Secure`, `SameSite=Strict`; the Mac keeps only its hash. It ends after 7 days without use and after 30 days (call). The Mac lists the devices and can remove each, which also cuts its connection.
- Off by default. Terminals can be turned off by themselves; a chat with Claude Code can still run what the user allows there.

## Terminals and chats

- The browser does not get the bytes. The Mac already has the screen in SwiftTerm, so it sends rows with their colors, only those that changed, and the browser draws them. So a page that connects again shows the truth at once, and the page needs no library.
- One process has one size. A terminal that is open in a browser has the width of the browser; it gets back the size of its pane when the browser leaves it, or with a click in it on the Mac.
- **Send must never answer a question of Claude Code.** The text is pasted, and Return follows only when the terminal shows it. Otherwise nothing is sent and the page says so. The keys below the text go through as they are.

## Changes

- The list, the diff with its colors, commit of the chosen files, push after a question with what would be pushed. A force push is only possible on the Mac (call).

## Not in the first version

Editing files, search, pull requests, issues, scripts, notifications, pictures for Claude.
