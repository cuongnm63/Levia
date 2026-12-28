"use strict"

const $ = id => document.getElementById(id)
const make = (tag, look = "", text = "") => {
  const element = document.createElement(tag)
  if (look) element.className = look
  if (text) element.textContent = text
  return element
}
const isWide = matchMedia("(min-width: 900px)"), isTouch = matchMedia("(pointer: coarse)")

// The connection

let socket = null, isWanted = false, tries = 0, lastNumber = 0, heard = 0, retry = 0
const waiting = new Map()

const tell = message => { if (socket?.readyState === 1) socket.send(JSON.stringify(message)) }

function ask(action, values = {}) {
  return new Promise((resolve, reject) => {
    if (socket?.readyState !== 1) return reject(new Error("Not connected to the Mac. Try again in a moment."))
    const id = ++lastNumber
    waiting.set(id, { resolve, reject })
    tell({ id, do: action, ...values })
  })
}

async function connect() {
  clearTimeout(retry)
  if (!isWanted || !me || socket) return
  let answer
  try { answer = await fetch("/api/session") } catch { return later() }
  if (answer.status === 401) return logIn()
  if (!answer.ok || !isWanted || socket) return socket || later()
  const mine = socket = new WebSocket(`${location.protocol === "https:" ? "wss" : "ws"}://${location.host}/api/socket`)
  mine.onopen = () => { tries = 0; heard = Date.now(); document.body.classList.remove("offline"); connected() }
  mine.onmessage = event => { heard = Date.now(); take(JSON.parse(event.data)) }
  mine.onclose = () => {
    if (socket !== mine) return
    socket = null
    document.body.classList.add("offline")
    for (const { reject } of waiting.values()) reject(new Error("The connection was lost. Look whether it was done before you try again."))
    waiting.clear()
    later()
  }
}

function later() {
  document.body.classList.add("offline")
  if (tries > 1 && !project && !$("open-projects").children.length) gate("away")
  clearTimeout(retry)
  retry = setTimeout(connect, Math.min(15000, 500 * 2 ** tries++))
}

setInterval(() => {
  if (!socket) return
  tell({ do: "ping" })
  // A phone that changes its network does not say that the old connection is dead.
  if (Date.now() - heard > 25000) { const old = socket; old.onclose(); old.close() }
}, 10000)
let hiddenAt = 0
document.addEventListener("visibilitychange", () => {
  if (document.hidden) return void (hiddenAt = Date.now())
  if (localStorage.getItem("hasPIN") && isWanted && Date.now() - hiddenAt > 900000) {
    gate("away")
    if (socket) { const old = socket; old.onclose(); old.close() }
  }
  tries = 0
  if (socket) { heard = Math.max(heard, Date.now() - 20000); tell({ do: "ping" }) } else connect()
})
addEventListener("online", () => { tries = 0; connect() })

function take(message) {
  if (message.id) {
    const waiter = waiting.get(message.id)
    waiting.delete(message.id)
    return message.error === undefined ? waiter?.resolve(message.ok) : waiter?.reject(new Error(message.error))
  }
  if (message.event === "project") showProject(message.value)
  if (message.event === "screen" && message.tab === tab) draw(message.value)
  if (message.event === "closed") { note("The project was closed on the Mac"); showProjects() }
}

// Notes and questions

let noteTimer = 0
function note(text) {
  $("note").textContent = text
  $("note").classList.add("on")
  clearTimeout(noteTimer)
  noteTimer = setTimeout(() => $("note").classList.remove("on"), Math.min(12000, 2500 + text.length * 40))
}
$("note").onclick = () => $("note").classList.remove("on")
const attempt = work => work.catch(error => note(error.message))

function question(title, text, button, lines = []) {
  const dialog = $("dialog"), [no, yes] = dialog.querySelectorAll("button")
  dialog.querySelector("h2").textContent = title
  dialog.querySelector("p").textContent = text
  dialog.querySelector("ul").replaceChildren(...lines.map(line => make("li", "", line)))
  yes.textContent = button
  return new Promise(resolve => {
    dialog.returnValue = ""
    no.onclick = () => dialog.close("no")
    yes.onclick = () => dialog.close("yes")
    dialog.onclose = () => resolve(dialog.returnValue === "yes")
    dialog.showModal()
  })
}

function choose(choices) {
  const menu = $("menu")
  menu.querySelector("ul").replaceChildren(...choices.map(([title, work]) => {
    const item = make("li"), button = make("button", "", title)
    button.onclick = () => { menu.close(); work() }
    item.append(button)
    return item
  }))
  menu.showModal()
}
$("menu").onclick = event => { if (event.target === $("menu")) $("menu").close() }

// Pages

let path = sessionStorage.getItem("path"), project = null

function page(id) {
  for (const name of ["gate", "projects", "project"]) $(name).hidden = name !== id
}

function gate(step, problem = "") {
  page("gate")
  $("gate").dataset.step = step
  $("gate-problem").textContent = problem
  if (step === "pin") $("pin").focus()
  if (step === "pair") lookForPairing()
}

// This phone

const isApple = /iPhone|iPad|iPod/.test(navigator.userAgent) || /Mac/.test(navigator.userAgent) && navigator.maxTouchPoints > 1
const isApp = navigator.standalone === true || matchMedia("(display-mode: standalone)").matches
let me = null

/// The key stays in the browser: not even this page can read it.
function keep(change) {
  return new Promise((resolve, reject) => {
    const opening = indexedDB.open("vibediff", 1)
    opening.onupgradeneeded = () => opening.result.createObjectStore("phone")
    opening.onerror = () => reject(opening.error)
    opening.onsuccess = () => {
      const action = opening.result.transaction("phone", change === undefined ? "readonly" : "readwrite"), store = action.objectStore("phone")
      const request = change === undefined ? store.get("me") : change ? store.put(change, "me") : store.delete("me")
      action.oncomplete = () => { opening.result.close(); resolve(request.result) }
      action.onerror = () => { opening.result.close(); reject(action.error) }
    }
  })
}

const post = (address, values) => fetch(address, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(values) })
const base64 = buffer => btoa(String.fromCharCode(...new Uint8Array(buffer)))
const pause = time => new Promise(resolve => setTimeout(resolve, time))

async function boot() {
  const code = new URLSearchParams(location.search).get("pair")
  $("tailnet").hidden = !location.hostname.endsWith(".ts.net")
  if (code) $("manifest").href = `/remote.webmanifest?pair=${encodeURIComponent(code)}`
  try { me = await keep() } catch { return gate("start", "This browser keeps nothing for the page. Is it a private window?") }
  if (me?.isWaiting) return waitForMac()
  if (me) { history.replaceState(null, "", "/"); return start() }
  if (isApple && !isApp) {
    $("install-code").hidden = !code
    $("install-code").querySelector("b").textContent = code ? `${code.slice(0, 4)} ${code.slice(4)}` : ""
    return gate("install")
  }
  if (code) pair(code); else gate("pair")
}
$("stay").onclick = () => { const code = new URLSearchParams(location.search).get("pair"); if (code) pair(code); else gate("pair") }

async function pair(code) {
  try {
    const keys = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, false, ["sign", "verify"])
    const answer = await post("/api/pair", { code, key: base64(await crypto.subtle.exportKey("raw", keys.publicKey)) })
    if (!answer.ok) return gate("pair", "This code is wrong or no longer good. Choose Add Phone on the Mac for a new one.")
    me = { ...await answer.json(), keys, isWaiting: true }
    await keep(me)
    waitForMac()
  } catch { gate("pair", "The Mac does not answer. Try again in a moment.") }
}

async function waitForMac() {
  $("number").textContent = me.number
  gate("wait")
  for (;;) {
    let status = 0
    try { status = (await post("/api/pair/state", { id: me.id })).status } catch {}
    if (status === 204) break
    if (status === 403) return forget("The Mac did not allow this phone.")
    await pause(1200)
  }
  delete me.isWaiting
  await keep(me)
  navigator.storage?.persist?.()
  history.replaceState(null, "", "/")
  start()
}

async function forget(problem) {
  isWanted = false
  me = null
  localStorage.clear()
  sessionStorage.clear()
  path = null
  await keep(null)
  gate("pair", problem)
}

let pairingTimer = 0
async function lookForPairing() {
  clearTimeout(pairingTimer)
  if ($("gate").hidden || $("gate").dataset.step !== "pair") return
  try { $("pair-form").hidden = !(await fetch("/api/pair")).ok } catch {}
  pairingTimer = setTimeout(lookForPairing, 2500)
}
$("pair-form").onsubmit = event => {
  event.preventDefault()
  pair(event.target.code.value)
  event.target.reset()
}

let isLoggingIn = false
async function logIn(pin = "") {
  if (isLoggingIn) return
  isLoggingIn = true
  try {
    const challenge = await (await fetch("/api/challenge")).text()
    const text = new TextEncoder().encode(`VibeDiff login\n${location.host}\n${challenge}`)
    const signature = base64(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, me.keys.privateKey, text))
    const answer = await post("/api/login", { id: me.id, challenge, signature, pin })
    if (answer.ok) {
      if (pin) localStorage.setItem("hasPIN", "1")
      connect()
    } else if (answer.status === 404) await forget("This phone was removed on the Mac.")
    else if (answer.status === 401) {
      localStorage.setItem("hasPIN", "1")
      gate("pin", (await answer.json()).isWrong ? "This PIN is wrong." : "")
    } else if (answer.status === 429) gate("pin", `Too many wrong PINs. Try again in ${wait((await answer.json()).seconds)}.`)
    else later()
  } catch { later() }
  isLoggingIn = false
}
const wait = seconds => seconds < 90 ? `${seconds} seconds` : `${Math.ceil(seconds / 60)} minutes`

$("pin").oninput = () => { if (/^[0-9]{6}$/.test($("pin").value)) $("pin-form").requestSubmit() }
$("pin-form").onsubmit = event => {
  event.preventDefault()
  const pin = $("pin").value
  $("pin").value = ""
  $("gate-problem").textContent = ""
  logIn(pin)
}

$("unpair").onclick = async () => {
  if (!await question("Unpair this phone?", "It needs a new code from the Mac to come back.", "Unpair")) return
  isWanted = false
  try { await fetch("/api/unpair", { method: "POST" }) } catch {}
  await forget("")
}

let installer = null
addEventListener("beforeinstallprompt", event => {
  event.preventDefault()
  installer = event
  $("install").hidden = false
})
$("install").onclick = () => { installer?.prompt(); installer = null; $("install").hidden = true }

function start() {
  isWanted = true
  tries = 0
  connect()
}

function connected() {
  if (path) enter(path); else { page("projects"); loadProjects() }
}

let projectTimer = 0
function showProjects() {
  path = null
  project = null
  sessionStorage.removeItem("path")
  if (tab) ask("detach").catch(() => {})
  tab = null
  page("projects")
  loadProjects()
}

async function loadProjects() {
  clearTimeout(projectTimer)
  if (path || $("projects").hidden) return
  try {
    const { open, recent } = await ask("projects")
    $("open-projects").replaceChildren(...open.map(one => projectRow(one.name, one.branch, one.changes ? `${one.changes} changed` : "", () => enter(one.path))))
    $("recent-projects").replaceChildren(...recent.map(one => projectRow(one.name, one.place, "", () => attempt(ask("open", { path: one.path }).then(() => enter(one.path))))))
    $("recent-title").hidden = !recent.length
  } catch {}
  projectTimer = setTimeout(loadProjects, 3000)
}

function projectRow(name, place, side, work) {
  const row = make("li"), button = make("button"), what = make("span", "what")
  what.append(make("strong", "", name), make("span", "", place))
  button.append(what, make("span", "side", side))
  button.onclick = work
  row.append(button)
  return row
}

async function enter(next) {
  if (path !== next) {
    project = null
    unchecked.clear()
    checkedOthers.clear()
    shownFile = null
    tab = null
    $("message").value = ""
    $("rows").replaceChildren()
    $("tabs").replaceChildren()
    $("name").textContent = next.split("/").pop()
    clearDiff()
    go("chat")
  }
  path = next
  sessionStorage.setItem("path", path)
  page("project")
  screen.isNew = true
  try { await ask("watch", { path }) } catch (error) {
    if (!socket) return
    note(error.message)
    return showProjects()
  }
  if (tab) attach(tab)
}

function go(view) {
  $("project").dataset.view = view
  if (view === "chat") { fit(); toEnd() }
}
for (const button of document.querySelectorAll("[data-go]")) button.onclick = () => go(button.dataset.go)
$("leave").onclick = showProjects

// The changes

const unchecked = new Set(), checkedOthers = new Set()
let shownFile = null, diffNumber = 0, isWorking = false

const isChecked = (file, isOther) => isOther ? checkedOthers.has(file) : !unchecked.has(file)
const chosen = () => [...project.files.filter(([file]) => isChecked(file, false)), ...project.others.filter(([file]) => isChecked(file, true))].map(([file]) => file)

function showProject(next) {
  const before = project
  project = next
  $("name").textContent = next.name
  for (const place of document.querySelectorAll(".place")) place.textContent = next.problem ?? next.branch
  const count = next.files.length
  $("to-changes").textContent = count ? `${count} changed` : "Changes"
  if (JSON.stringify([before?.files, before?.others]) !== JSON.stringify([next.files, next.others])) {
    showFiles()
    if (shownFile) loadDiff(true)
  }
  enable()
  showTabs()
}

function showFiles() {
  const rows = [...project.files.map(file => fileRow(file, false))]
  if (project.others.length) {
    rows.push(make("li", "group", "Not in git yet"), ...project.others.map(file => fileRow(file, true)))
  }
  $("files").replaceChildren(...rows)
  $("no-changes").hidden = rows.length > 0
  const all = $("all-files"), number = chosen().length, total = project.files.length
  all.hidden = !total
  const own = project.files.filter(([file]) => !unchecked.has(file)).length
  all.setAttribute("aria-checked", own === total ? "true" : own ? "mixed" : "false")
  all.replaceChildren(make("i"), make("span", "", `${number} ${number === 1 ? "file" : "files"} in the commit`))
}

function fileRow([file, mark], isOther) {
  const row = make("li", file === shownFile ? "shown" : ""), check = make("button", "check"), open = make("button"), what = make("span", "what")
  const parts = file.split("/"), name = parts.pop()
  check.setAttribute("role", "checkbox")
  check.setAttribute("aria-checked", isChecked(file, isOther))
  check.setAttribute("aria-label", `${name} in the commit`)
  check.append(make("i"))
  check.onclick = () => {
    const set = isOther ? checkedOthers : unchecked
    if (!set.delete(file)) set.add(file)
    showFiles()
    enable()
  }
  what.append(make("strong", "", name), make("span", "", parts.join("/")))
  open.append(what, make("span", `mark ${{ "!": "bad", "?": "new" }[mark] ?? mark}`, mark))
  open.onclick = () => { shownFile = file; showFiles(); clearDiff(); go("diff"); loadDiff() }
  row.append(check, open)
  return row
}

$("all-files").onclick = () => {
  if (project.files.every(([file]) => !unchecked.has(file))) project.files.forEach(([file]) => unchecked.add(file)); else unchecked.clear()
  showFiles()
  enable()
}

function enable() {
  const canWork = project && !isWorking && !project.isBusy
  const canCommit = canWork && !project.isStopped && chosen().length > 0 && $("message").value.trim() !== ""
  $("commit").disabled = $("commit-push").disabled = !canCommit
  $("push").disabled = !canWork
}
$("message").oninput = enable

async function work(action) {
  if (isWorking) return
  isWorking = true
  enable()
  try { await action() } catch (error) { note(error.message) }
  isWorking = false
  enable()
}

async function commit() {
  const message = $("message").value
  await ask("commit", { paths: chosen(), message })
  if ($("message").value === message) $("message").value = ""
  checkedOthers.clear()
  note("Committed")
}

async function push() {
  const plan = await ask("plan")
  if (!plan.commit) return note(plan.text)
  const what = plan.count ? `${plan.count} ${plan.count === 1 ? "commit" : "commits"} to ${plan.target}` : plan.target
  if (!await question("Push?", plan.isNew ? `${what}, a new branch there.` : `${what}.`, "Push", plan.commits)) return
  await ask("push", { commit: plan.commit })
  note("Pushed")
}
$("commit").onclick = () => work(commit)
$("commit-push").onclick = () => work(async () => { await commit(); await push() })
$("push").onclick = () => work(push)

// One change

function clearDiff() {
  diffNumber++
  $("diff-rows").replaceChildren()
  $("diff-name").textContent = shownFile?.split("/").pop() ?? ""
  $("diff-place").textContent = shownFile?.split("/").slice(0, -1).join("/") ?? ""
  $("diff-count").textContent = ""
  $("diff-empty").hidden = shownFile !== null
  $("diff-scroll").scrollTop = 0
  isWhole = false
  $("ask").disabled = shownFile === null
}

let isWhole = false
async function loadDiff(isAgain = false) {
  const number = ++diffNumber, file = shownFile
  let diff
  try { diff = await ask("diff", { path: file, whole: isWhole }) } catch (error) { diff = { message: error.message } }
  if (number !== diffNumber) return
  $("diff-empty").hidden = !diff.message
  $("diff-empty").textContent = diff.message ?? "Choose a file to see its changes"
  if (diff.message) return $("diff-rows").replaceChildren()
  $("diff-count").replaceChildren(make("span", "plus", `+${diff.added} `), make("span", "minus", `−${diff.removed}`))
  const place = $("diff-scroll").scrollTop
  $("diff-rows").replaceChildren(...diff.rows.map(diffRow), ...(diff.more ? [make("p", "empty", `${diff.more} more lines are only shown on the Mac`)] : []))
  $("diff-scroll").scrollTop = isAgain ? place : 0
}

function diffRow([kind, number, runs]) {
  if (kind === "f") {
    const button = make("button", "", `${number} unchanged lines`)
    button.onclick = () => { isWhole = true; loadDiff(true) }
    return button
  }
  const row = make("div", kind), code = make("code")
  for (const run of runs) {
    if (typeof run === "string") { code.append(run); continue }
    const [text, look, isMarked] = run
    code.append(make(isMarked ? "mark" : "span", look ? `t${look}` : "", text))
  }
  row.append(make("span", "", String(number)), code)
  return row
}

$("next").onclick = () => {
  const files = [...project.files, ...project.others].map(([file]) => file)
  if (!files.length) return go("changes")
  shownFile = files[(files.indexOf(shownFile) + 1) % files.length]
  showFiles()
  clearDiff()
  loadDiff()
}
$("ask").onclick = () => {
  if (!project.chats.some(chat => chat.id === tab)) select(project.chats[0]?.id)
  $("text").value = `@${shownFile} ${$("text").value}`
  go("chat")
  grow()
  $("text").focus()
}

// Chats and terminals

let tab = null
const drafts = new Map()
const tabs = () => [...(project?.chats ?? []).map(one => ({ ...one, isChat: true })), ...(project?.terminals ?? [])]
const shownTab = () => tabs().find(one => one.id === tab)

function showTabs() {
  const all = tabs()
  if (!all.some(one => one.id === tab)) select(all[0]?.id ?? null)
  $("tabs").replaceChildren(...all.map(one => {
    const part = $("tab").content.cloneNode(true).firstElementChild, [open, close] = part.children
    part.classList.toggle("shown", one.id === tab)
    open.textContent = one.title
    open.setAttribute("aria-selected", one.id === tab)
    if (one.account) open.title = `${one.title}, ${one.account}`
    open.onclick = () => { select(one.id); showTabs() }
    close.onclick = () => closeTab(one)
    return part
  }))
  const one = shownTab()
  $("ended").hidden = !one?.problem
  $("ended").firstElementChild.textContent = one?.problem ?? ""
  $("text").placeholder = one && !one.isChat ? "Type a command" : "Message Claude"
}

function select(id) {
  if (id === tab) return
  if (tab) drafts.set(tab, $("text").value)
  tab = id
  $("text").value = drafts.get(id) ?? ""
  grow()
  $("rows").replaceChildren()
  $("cursor").hidden = true
  if (id) attach(id); else ask("detach").catch(() => {})
}

function attach(id) {
  const { cols, rows } = measure()
  screen.cols = cols
  screen.height = rows
  attempt(ask("attach", { tab: id, cols, rows }))
}

$("add").onclick = () => {
  const add = (action, values) => () => attempt(ask(action, values).then(id => { select(id); $("text").focus() }))
  const choices = [["New Chat", add("newChat")], ["Continue Last Conversation", add("newChat", { continues: true })]]
  if (project?.terminals) choices.push(["New Terminal", add("newTerminal")])
  choose(choices)
}

async function closeTab(one) {
  if (one.isChat && !await question(`Close “${one.title}”?`, "This ends Claude Code in this tab, on the Mac too. The conversation is kept.", "Close")) return
  try {
    if (await ask("close", { tab: one.id }) === "busy" && await question(`Close “${one.title}”?`, "A command is still running in it. Closing the terminal stops it.", "Close")) await ask("close", { tab: one.id, isSure: true })
  } catch (error) { note(error.message) }
}
$("again").onclick = () => attempt(ask("again", { tab }))

// The screen of a terminal

const screen = { lines: new Map(), top: 0, cols: 0, height: 0, isNew: true }
const lineHeight = 18

function measure() {
  const probe = make("span", "", "0".repeat(100)), box = $("screen")
  $("rows").append(probe)
  const width = probe.getBoundingClientRect().width / 100
  probe.remove()
  return { cols: Math.max(20, Math.min(400, Math.floor((box.clientWidth - 16) / width) || 80)), rows: Math.max(4, Math.min(200, Math.floor((box.clientHeight - 12) / lineHeight) || 24)) }
}

/// A keyboard that covers half of a phone changes nothing: Claude Code would draw everything again for it.
function fit() {
  if (!tab || !$("screen").clientWidth) return
  const { cols, rows } = measure()
  if (cols === screen.cols && (rows === screen.height || isTouch.matches && rows < screen.height)) return
  screen.cols = cols
  screen.height = rows
  tell({ do: "size", cols, rows })
}
let fitTimer = 0
new ResizeObserver(() => { clearTimeout(fitTimer); fitTimer = setTimeout(fit, 120); if (isAtEnd) toEnd() }).observe($("screen"))
visualViewport?.addEventListener("resize", () => {
  document.body.style.height = isTouch.matches ? `${visualViewport.height}px` : ""
  scrollTo(0, 0)
})

let isAtEnd = true
$("screen").onscroll = () => { const box = $("screen"); isAtEnd = box.scrollHeight - box.scrollTop - box.clientHeight < 40 }
const toEnd = () => { $("screen").scrollTop = $("screen").scrollHeight }

function draw(next) {
  const box = $("rows"), wasAtEnd = isAtEnd
  if (next.new) {
    screen.lines.clear()
    box.replaceChildren()
    $("screen").style.color = next.color ?? ""
    $("screen").style.background = next.background ?? ""
    screen.back = next.background ?? "var(--back)"
    screen.front = next.color ?? "var(--text)"
  }
  for (const [number, runs] of next.rows) {
    const line = make("div")
    for (const run of runs) line.append(typeof run === "string" ? run : piece(run))
    const old = screen.lines.get(number)
    if (old) old.replaceWith(line); else box.append(line)
    screen.lines.set(number, line)
  }
  screen.top = next.top
  // Old rows cost memory on a phone.
  for (const [number, line] of screen.lines) {
    if (screen.lines.size <= 3000) break
    line.remove()
    screen.lines.delete(number)
  }
  const cursor = $("cursor"), line = screen.lines.get(next.cursor[0]), one = shownTab()
  // Claude Code draws its own.
  cursor.hidden = !line || !one || one.isChat
  if (!cursor.hidden) {
    cursor.style.top = `${line.offsetTop + box.offsetTop}px`
    cursor.style.left = `calc(8px + ${next.cursor[1]}ch)`
  }
  if (wasAtEnd || next.new) toEnd()
}

const looks = [[1, "bold"], [2, "underline"], [32, "dim"], [64, "italic"], [128, "struck"], [256, "fixed"]]
function piece([text, color, background, style, width]) {
  const span = make("span", looks.filter(([bit]) => style & bit).map(([, name]) => name).join(" "), style & 16 ? " ".repeat(width) : text)
  if (style & 8) [color, background] = [background ?? screen.back, color ?? screen.front]
  if (color) span.style.color = color
  if (background) span.style.background = background
  if (style & 256) span.style.width = `${width}ch`
  return span
}

// Typing

let hasCtrl = false
function setCtrl(isOn) {
  hasCtrl = isOn
  $("ctrl").setAttribute("aria-pressed", isOn)
}
$("ctrl").onclick = () => { setCtrl(!hasCtrl); $("text").focus() }
const control = letter => { const code = letter.toUpperCase().charCodeAt(0); return code >= 64 && code < 96 ? String.fromCharCode(code - 64) : null }

// The keyboard of a phone stays as it is.
$("keys").onpointerdown = event => event.preventDefault()
for (const button of document.querySelectorAll("[data-key], [data-text]")) button.onclick = () => {
  isAtEnd = true
  tell(button.dataset.key ? { do: "key", key: button.dataset.key } : { do: "key", text: button.dataset.text })
}

function grow() {
  const field = $("text")
  field.style.height = "auto"
  field.style.height = `${Math.min(140, field.scrollHeight + 2)}px`
}
$("text").oninput = grow
$("text").addEventListener("beforeinput", event => {
  if (!hasCtrl || !event.data) return
  const code = control(event.data)
  event.preventDefault()
  setCtrl(false)
  if (code) tell({ do: "key", text: code })
})
$("text").onkeydown = event => {
  if (event.key !== "Enter" || event.isComposing || event.shiftKey) return
  if (isTouch.matches && shownTab()?.isChat) return
  event.preventDefault()
  $("composer").requestSubmit()
}

let isSending = false
$("composer").onsubmit = async event => {
  event.preventDefault()
  const field = $("text"), text = field.value, to = tab
  if (isSending || !to) return
  if (!text.trim()) return
  isSending = true
  isAtEnd = true
  try {
    if (await ask("send", { text })) {
      if (tab === to && field.value === text) field.value = ""
      drafts.delete(to)
      grow()
    } else note("Claude Code did not take the text. Is it asking something? Answer with the keys first.")
  } catch (error) { note(error.message) }
  isSending = false
}

const keys = { ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right", Home: "home", End: "end" }
const texts = { Enter: "\r", Backspace: "\x7f", Tab: "\t", Escape: "\x1b", Delete: "\x1b[3~" }
$("screen").onkeydown = event => {
  if (event.metaKey || event.isComposing || !tab) return
  let message = null
  if (event.ctrlKey && !event.altKey && event.key.length === 1) { const code = control(event.key); if (code) message = { text: code } }
  else if (keys[event.key] && !event.shiftKey) message = { key: keys[event.key] }
  else if (event.key === "Tab" && event.shiftKey) message = { text: "\x1b[Z" }
  else if (event.key === "Enter" && event.shiftKey) message = { text: "\x1b\r" }
  else if (texts[event.key]) message = { text: texts[event.key] }
  else if (event.key.length === 1 && !event.ctrlKey) message = { text: event.key }
  if (!message) return
  event.preventDefault()
  isAtEnd = true
  tell({ do: "key", ...message })
}
$("screen").addEventListener("paste", event => {
  const text = event.clipboardData.getData("text")
  if (!text) return
  event.preventDefault()
  tell({ do: "key", text, isPaste: true })
})

enable()
boot()
navigator.serviceWorker?.register("/worker.js").catch(() => {})
