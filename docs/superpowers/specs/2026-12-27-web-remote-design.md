# VibeDiff in a browser

A web page, served by the VibeDiff that runs on the user's Mac and reached through a server the user rents: chat with the same Claude Code sessions, terminals, changes, commit and push. It takes the place of the iPhone app that was designed on 2026-12-25 and never built, and keeps the look of its pictures.

"(call)" marks a choice made here, open to correction.

## Decided by the user

- A web page that can be installed as an app (PWA), nothing from a store. Their own server in between, no service of a third party.
- First a login with a user name, a password and a code from an authenticator app; then, before it was released: no password, the phone is paired by a QR code, and a 6-digit PIN is an option.
- Terminals too, so that `ssh` works from there. It has to work while the Mac is locked.

## Approaches

1. **The server ends the encryption** (a reverse proxy there). Least work on the Mac, but whoever takes over the server reads the password and everything after it.
2. **The Mac ends the encryption; the server only passes bytes on.** Chosen. The certificate's key never leaves the Mac, and the server needs no program besides `sshd` and systemd.
3. **A VPN of the user's own (WireGuard).** Safest, but every device needs a program.
4. **Tailscale**, which is 3 without the work. Chosen by the user on 2026-12-28, before the server was tried: no server, no domain and no Caddy to look after. It is the way the window offers first; the server stays as the other one.
5. **The router at home and a domain** (asked for by the user on 2026-12-28, who has a domain at Cloudflare and got a public address from the provider). No server and no third party in the way. The user named ddclient; VibeDiff does its part itself, because it is two requests and one program less to set up.

## The way of a request

    browser  --WireGuard, TLS-->  Tailscale on the Mac  -->  VibeDiff on 127.0.0.1

- `tailscale status --json` says the name of the Mac and whether HTTPS is on. Without HTTPS the browser gives the page no keys and no Home Screen.
- `tailscale serve --https=443` runs as long as remote access is on. In the foreground, because one in the background would stay after VibeDiff. It takes care of the certificate and leaves `Host` as it is.
- The page is for the user's own devices only, and the pairing below stays: another person or a stolen device in the same network gets nothing.
- Tailscale can say who asks (`Tailscale-User-Login`), but any program on this Mac can send the same header to our port. It is not used.
- What stays: Tailscale hands out the keys of the devices and could add one of its own; it would not be paired.

With the router:

    browser  --TLS-->  router :443  -->  Caddy on the Mac :443  -->  VibeDiff on 127.0.0.1

- VibeDiff asks ip.me for the address every five minutes, sooner when nothing comes through, and sets an A record that lives a minute. First the record, then Caddy: the certificate needs the name.
- Port 443 on the Mac as well (chosen by the user): the rule in the router has the same number twice, and some routers cannot do it otherwise. macOS needs no administrator for it. Tailscale holds it only while it serves something.
- Some routers do not let the Mac reach itself from inside. With a valid certificate on its own port the window then says that it is ready but could not look from outside.
- Not covered: a provider that shares one address between homes. ip.me then answers, but nothing comes in.

With a server:

    browser  --TLS-->  server :443  --ssh -R-->  Caddy on the Mac  -->  VibeDiff on 127.0.0.1

- VibeDiff keeps an `ssh -N -R` to the server open and starts it again when it ends. It uses a key of its own, which the server lets do nothing but listen on `127.0.0.1:8443`.
- On the server `systemd-socket-proxyd` passes port 443 to that one.
- Caddy, which the user installs with Homebrew, gets the certificate from Let's Encrypt (by TLS-ALPN, so port 443 is enough) and passes requests to VibeDiff.
- VibeDiff listens on 127.0.0.1 only. A request whose `Host` is not the chosen name is refused; so is one with another `Origin` that changes something or opens a WebSocket.

What stays: who controls the server or the domain can get a certificate of their own and show a false login page.

## Pairing and login

- An IMEI, which the user asked about, cannot be read by a web page, and it is no secret. A key that the phone makes does what was wanted: ECDSA P-256 from WebCrypto, not extractable, kept in IndexedDB.
- The Mac shows a QR code with the address and eight characters (40 bits), good for one phone, ten minutes and ten wrong tries (call). The phone sends its public key with it. The Mac asks the user, and both show four digits made from the key, so that another phone that was faster is noticed.
- Every login signs a challenge of the Mac, together with the name of the host. A challenge is good once and for a minute; it carries its own proof, so asking for many costs the Mac no memory.
- Sessions are a random 256-bit token in a `__Host-` cookie, `HttpOnly`, `Secure`, `SameSite=Strict`. They are only in memory and end after a day without use; the phone then logs in again by itself.
- With a PIN they end after 15 minutes without use (call), and the phone asks. After five wrong ones it waits, from one minute up to an hour. Only a phone with a valid signature gets that far, so nobody else can lock it.
- A page that is not paired shows nothing to type in, except while the Mac shows a code.
- Off by default. Terminals can be turned off by themselves; a chat with Claude Code can still run what the user allows there.

## On the Home Screen

- iOS keeps what Safari and an app on the Home Screen know apart, and Safari deletes the keys of a page after seven days without use. So on an iPhone the page asks to be installed before it pairs. The manifest takes the code along in `start_url`; if iOS drops it, the code can be typed.
- A service worker keeps the page itself, and nothing of a project, so that it opens and says so when the Mac does not answer.

## Terminals and chats

- The browser does not get the bytes. The Mac already has the screen in SwiftTerm, so it sends rows with their colors, only those that changed, and the browser draws them. So a page that connects again shows the truth at once, and the page needs no library.
- One process has one size. A terminal that is open in a browser has the width of the browser; it gets back the size of its pane when the browser leaves it, or with a click in it on the Mac.
- **A chat is messages, not a picture of its terminal** (2026-12-28). Its terminal keeps the size it has on the Mac, whatever the phone shows; `Show Claude Code's Terminal` shows it as wide as it is there, for menus that messages cannot show.
- The messages come from Claude Code's own file of the conversation, read while it grows, only its last 4 MB. Which file that is, and whether Claude is working, say three hooks (`ChatRecord`) that every chat gets with `--settings`, for this run only and besides the user's own: guessing by the newest file would mix up two tabs, `/clear` and `/resume`. They write into a folder of the app and nothing to their output.
- The format of the file is internal to Claude Code. What cannot be read is left out, and the terminal still shows it.
- A question is read from the screen, because the file does not have it: numbered answers, one of them marked, and below them how to leave with Esc. The page shows them as buttons. An answer names the question that was shown, and the Mac looks at the screen again before it types the number.
- **Send must never answer a question of Claude Code.** The text is pasted, and Return follows only when the terminal shows it. Otherwise nothing is sent and the page says so. The keys below the text go through as they are.

## Changes

- The list, the diff with its colors, commit of the chosen files, push after a question with what would be pushed. A force push is only possible on the Mac (call).

## The tabs of a project

Asked for by the user on 2026-12-28: tabs Code, Changes, Chat and More, the projects at the top left, the branch and what can be done with it at the top right.

- Code is the tree of folders and files, read a folder at a time. Two buttons, as asked for by the user, do what ⇧⌘N and ⇧⌘F do on the Mac: Find File finds files and folders by name, Find in Files text, with case, whole words, regular expressions and one folder to look in. An open file or diff has what ⌘F does. A file is read only; Markdown can be read as it looks.
- More has what the bar at the left of the Mac's window has besides these: pull requests, Linear only if the project shows it, scripts, terminals and the git log (call: terminals moved here from Chat, so that Chat is only Claude).
- The tabs are at the bottom, where a thumb reaches them (call), and go away while the keyboard is open. Each one remembers how deep one went; a second tap goes back to its beginning.
- Pull requests and issues can be answered as on the Mac, with the same questions before Approve, Request Changes and Merge. Comments on new lines are only possible on the Mac (call).
- The branch menu does what loses nothing. Deleting a branch with commits of its own, deleting one on the remote and a forced push stay on the Mac (call).
- The page tells the Mac what it shows, so nothing is asked of GitHub or Linear that nobody looks at.

## Not in it

Editing files, notifications, pictures for Claude.
