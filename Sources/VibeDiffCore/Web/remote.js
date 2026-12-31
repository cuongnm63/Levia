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
  if (tries > 1 && !project && !projects) gate("away")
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
  if (message.event === "chat" && message.tab === tab) talk(message.value)
  if (message.event === "look") seen(message.at, message.value)
  if (message.event === "closed") { note("The project was closed on the Mac"); showProjects() }
}

// Notes and questions

let noteTimer = 0
/// `is`: done, error or info.
function note(text, is = "info") {
  const box = $("note"), time = Math.min(12000, (is === "error" ? 4000 : 2500) + text.length * 40)
  clearTimeout(noteTimer)
  box.querySelector("p").textContent = text
  box.dataset.is = is
  box.ariaLive = is === "error" ? "assertive" : "polite"
  box.style.setProperty("--time", `${time}ms`)
  box.style.translate = ""
  box.classList.remove("on", "off")
  // Shown anew, it stands above a dialog that was opened since, and moves again.
  if (box.showPopover) { box.hidePopover(); box.showPopover() }
  void box.offsetWidth
  box.classList.add("on")
  noteTimer = setTimeout(endNote, time)
}
function endNote() {
  const box = $("note")
  if (!box.classList.contains("on")) return
  clearTimeout(noteTimer)
  box.classList.replace("on", "off")
}
/// A tap ends it, and so does pushing it up.
$("note").onpointerdown = event => {
  const box = $("note"), from = event.clientY
  box.setPointerCapture(event.pointerId)
  box.onpointermove = ({ clientY }) => { box.style.translate = `0 ${Math.min(0, clientY - from)}px` }
  box.onpointerup = ({ clientY }) => { if (Math.abs(clientY - from) < 6 || clientY < from - 20) endNote(); else box.style.translate = "" }
  box.onpointercancel = () => { box.style.translate = "" }
  box.onlostpointercapture = () => { box.onpointermove = box.onpointerup = null }
}
const attempt = work => work.catch(error => note(error.message, "error"))

/// The browser would give the focus to the first button, and give it back to the field below, with the keyboard.
function showDialog(dialog) {
  if (isTouch.matches) document.activeElement?.blur()
  dialog.tabIndex = -1
  dialog.showModal()
  dialog.focus({ preventScroll: true })
}

/// Without `button` it only says something.
function question(title, text, button, lines = []) {
  const dialog = $("dialog"), [no, yes] = dialog.querySelectorAll("button")
  dialog.querySelector("h2").textContent = title
  dialog.querySelector("p").textContent = text
  dialog.querySelector("ul").replaceChildren(...lines.map(line => make("li", "", line)))
  no.hidden = !button
  yes.textContent = button ?? "OK"
  return new Promise(resolve => {
    dialog.returnValue = ""
    no.onclick = () => dialog.close("no")
    yes.onclick = () => dialog.close("yes")
    dialog.onclose = () => resolve(dialog.returnValue === "yes")
    showDialog(dialog)
  })
}

function choose(choices) {
  const menu = $("menu")
  menu.querySelector("ul").replaceChildren(...choices.map(([title, work, detail, before]) => {
    if (!work) return make("li", "group", title)
    const item = make("li"), button = make("button", "", title)
    if (before) { button.className = "with-icon"; button.prepend(before) }
    if (detail) button.append(typeof detail === "string" ? make("span", "", detail) : detail)
    button.onclick = () => { menu.close(); work() }
    item.append(button)
    return item
  }))
  if (!menu.open) showDialog(menu)
}
$("menu").onclick = event => { if (event.target === $("menu")) $("menu").close() }

// Pages

const openedWith = new URLSearchParams(location.search)
let path = openedWith.get("at") || sessionStorage.getItem("path"), project = null
/// The chat of a notification, until its project is there.
let wantedChat = openedWith.get("chat")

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
  projects = null
  closedGroups.clear()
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

const unpair = async () => {
  if (!await question("Unpair this phone?", "It needs a new code from the Mac to come back.", "Unpair")) return
  isWanted = false
  if (canPush) navigator.serviceWorker.ready.then(worker => worker.pushManager.getSubscription()).then(one => one?.unsubscribe()).catch(() => {})
  try { await fetch("/api/unpair", { method: "POST" }) } catch {}
  await forget("")
}

// Notifications while the page is closed

const canPush = "Notification" in window && "PushManager" in window && "serviceWorker" in navigator
const fromBase64 = text => Uint8Array.from(atob(text.replace(/-/g, "+").replace(/_/g, "/")), one => one.charCodeAt(0))

async function turnOnPush() {
  // First of all: Safari only asks right after a tap.
  if (await Notification.requestPermission() !== "granted") return note("Notifications are not allowed. Allow them for Levia in the settings of this phone.", "error")
  const key = await ask("pushKey"), worker = await navigator.serviceWorker.ready
  // It may belong to an earlier key of the Mac.
  await (await worker.pushManager.getSubscription())?.unsubscribe()
  const { endpoint, keys } = (await worker.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: fromBase64(key) })).toJSON()
  await ask("push", { endpoint, key: keys.p256dh, auth: keys.auth })
  note("This phone tells you when Claude asks or is done", "done")
}

async function turnOffPush() {
  await ask("push", { isOff: true })
  await (await (await navigator.serviceWorker.ready).pushManager.getSubscription())?.unsubscribe()
  note("Notifications are off")
}

function goToChat({ path: place, chat }) {
  if (!place || !me || me.isWaiting) return
  wantedChat = chat
  if (place !== path) { if (socket) enter(place); else path = place } else if (project) showWantedChat()
}

function showWantedChat() {
  const id = wantedChat
  wantedChat = null
  if (!id || !project.chats.some(one => one.id === id)) return
  goTo("chat")
  setSide("chats")
  select(id)
  showTabs()
  render()
}
navigator.serviceWorker?.addEventListener("message", event => goToChat(event.data))
const tellVisible = () => tell({ do: "visible", is: !document.hidden })
document.addEventListener("visibilitychange", tellVisible)

$("projects-more").onclick = async () => {
  let push = []
  if (canPush) {
    const isOn = Notification.permission === "granted" && await ask("push").catch(() => false)
    push = [isOn ? ["Turn off notifications", () => attempt(turnOffPush())] : ["Turn on notifications", () => attempt(turnOnPush()), "When Claude asks or is done, also while this is closed"]]
  }
  choose([...push, ...(installer ? [["Install Levia", install]] : []), ["Unpair this phone", unpair, "Its key is thrown away"]])
}
let installer = null
addEventListener("beforeinstallprompt", event => {
  event.preventDefault()
  installer = event
})
const install = () => { installer?.prompt(); installer = null }

function start() {
  isWanted = true
  tries = 0
  connect()
}

function connected() {
  look.told = null
  tellVisible()
  if (path) enter(path); else { page("projects"); loadProjects() }
}

function showProjects() {
  $("find-project").value = ""
  path = null
  project = null
  sessionStorage.removeItem("path")
  ask("leave").catch(() => {})
  tab = null
  page("projects")
  loadProjects()
}

async function enter(next) {
  $("switcher").close()
  // A reload or a notification sets the path before the project was entered.
  if (path !== next || !project) {
    project = null
    unchecked.clear()
    tab = null
    $("message").value = ""
    $("rows").replaceChildren()
    clearTalk()
    $("tabs").replaceChildren()
    $("tabs").shown = null
    $("name").textContent = next.split("/").pop()
    $("branch-name").textContent = ""
    forgetPlaces()
  }
  path = next
  sessionStorage.setItem("path", path)
  page("project")
  render()
  screen.isNew = true
  try { await ask("watch", { path }) } catch (error) {
    if (!socket) return
    note(error.message, "error")
    return showProjects()
  }
  if (tab) attach(tab)
  lookAgain()
}

// The places of a project. Each tab at the bottom remembers how deep one went in it.

const lists = ["code", "changes", "more", "pulls", "issues", "scripts", "log"], areas = ["code", "changes", "chat", "more"]
let stacks = {}, area = "chat", lastArea = "changes"
/// What the views show, by `key`.
const filled = {}
const isDetail = place => place.view !== "chat" && !lists.includes(place.view)

function forgetPlaces() {
  stacks = Object.fromEntries(areas.map(name => [name, [{ view: name }]]))
  for (const view in filled) delete filled[view]
  forgetParts()
}

/// With several columns the chat always has its own.
const shownStack = () => stacks[isWide.matches && area === "chat" ? lastArea : area]

function goTo(name) {
  if (area === name) stacks[name] = [{ view: name }]
  area = name
  if (name !== "chat") lastArea = name
  render()
}

/// `after`: the view that was tapped in. What was opened from it before goes.
function open(place, after) {
  const stack = shownStack(), index = stack.findLastIndex(one => one.view === after)
  if (index >= 0) stack.splice(index + 1)
  stack.push(place)
  render()
}

/// Leaves `view`, and with it what was opened from there.
function back(view) {
  const stack = shownStack(), index = view ? stack.findLastIndex(one => one.view === view) : stack.length - 1
  if (index > 0) stack.splice(index)
  render()
}
for (const button of document.querySelectorAll(".back")) button.onclick = () => button.closest("#side") && isWide.matches ? showSide("chats") : back(button.closest("section").id)
for (const button of document.querySelectorAll("[data-area]")) button.onclick = () => goTo(button.dataset.area)
isWide.addEventListener("change", () => { if (!$("project").hidden) render() })

function render() {
  const wide = isWide.matches, stack = shownStack(), place = stack.at(-1), list = stack.findLast(one => lists.includes(one.view)), detail = stack.findLast(isDetail)
  const shown = wide ? [list, detail ?? { view: "nothing" }, { view: "chat" }] : [place]
  for (const section of document.querySelectorAll("#project > section")) section.hidden = !shown.some(one => one.view === section.id)
  paintFull()
  $("top").hidden = !wide && place !== stack[0]
  for (const button of document.querySelectorAll("#project > section:not(#chat) > header > .back")) {
    const index = stack.findLastIndex(one => one.view === button.closest("section").id)
    button.hidden = wide && (index < 1 || isDetail(stack[index]) && !isDetail(stack[index - 1]))
  }
  for (const button of document.querySelectorAll("[data-area]")) button.toggleAttribute("aria-current", button.dataset.area === (wide && area === "chat" ? lastArea : area))
  if (!wide && place.view === "chat") setSide(place.side ?? "chats", place)
  for (const one of shown) {
    if (!one.fill || filled[one.view] === one.key) continue
    filled[one.view] = one.key
    one.fill()
  }
  if (shown.some(one => one.view === "chat")) { fit(); toEnd(); if (isTalkAtEnd) toLatest() }
  if (shown.some(one => one.view === "code")) showCode()
  if (project) { showFiles(); showDoing() }
  tellLook(shown, stack)
}

// What Claude does, in every place of the project

const quiet = { is: "quiet", text: "", since: null }, urgency = ["asks", "works", "done", "quiet"]
const isLongAgo = status => status.is === "done" && Date.now() / 1000 - status.since > 43200

/// A question mark, a ring that turns, or a tick.
function sign(is) {
  const mark = make("i", `sign ${is}`, is === "asks" ? "?" : "")
  if (is === "done") mark.append(icon("check"))
  return mark
}

function tellDoing(element, { is, text, since }, isShort = false) {
  const time = since && Date.now() / 1000 - since >= 60 ? ago(since) : ""
  element.className = `doing ${is}`
  element.replaceChildren(sign(is), make("span", "", is === "asks" ? isShort ? "Asks" : "Claude asks" : is === "works" ? isShort ? time || "Working" : text : isShort || !time ? `Done ${time}` : `Done ${time} ago`))
}

function showDoing() {
  const wide = isWide.matches, inChat = wide || area === "chat" && side === "chats", chats = project.chats.map(one => ({ ...one, status: isLongAgo(one.status) ? quiet : one.status }))
  const first = chats.toSorted((a, b) => urgency.indexOf(a.status.is) - urgency.indexOf(b.status.is))[0], all = first?.status ?? quiet
  const top = $("doing"), mark = $("chat-mark"), state = $("state"), own = chats.find(one => one.id === tab)
  top.hidden = inChat || all.is === "quiet"
  if (!top.hidden) tellDoing(top, all)
  top.onclick = () => { goTo("chat"); setSide("chats"); select(first.id); showTabs(); render() }
  mark.hidden = !["asks", "works"].includes(all.is)
  mark.className = `sign ${all.is}`
  mark.textContent = all.is === "asks" ? "?" : ""
  // The conversation knows it a moment earlier.
  const now = !own || side !== "chats" ? quiet : isRaw ? own.status : asked ? { is: "asks" } : isBusy ? { ...own.status, is: "works" } : own.status.is === "done" ? own.status : quiet
  state.hidden = now.is === "quiet"
  if (!state.hidden) tellDoing(state, now, true)
  if (isBusy) $("working").replaceChildren(sign("works"), make("span", "", own?.status.is === "works" ? own.status.text : "Working"))
  const files = project.files, sum = at => files.reduce((all, file) => all + (file[at] ?? 0), 0)
  $("talk").classList.toggle("asking", !!asked)
  $("review").hidden = !files.length || !items.length || isBusy || !!asked || !!panel
  $("review-text").textContent = `${count(files.length, "file")} changed`
  $("review-count").replaceChildren(...counts(sum(2), sum(3)))
  const account = $("account")
  account.hidden = !inChat || side !== "chats" || !own
}
$("review").onclick = () => goTo("changes")
setInterval(() => { if (project && !document.hidden) showDoing() }, 20000)

/// Lines added and removed; nothing when that is not known.
const counts = (added, removed) => added || removed ? [make("span", "plus", added ? `+${added}` : ""), make("span", "minus", removed ? `−${removed}` : "")] : []

// The changes

const unchecked = new Set()
let isWorking = false

const chosen = () => project.files.filter(([file]) => !unchecked.has(file)).map(([file]) => file)

function showProject(next) {
  const before = project
  project = next
  $("name").textContent = next.name
  $("branch-name").textContent = next.doing ?? next.branch
  $("branch").hidden = !next.branch
  $("branch-news").hidden = !next.news || !!next.doing
  $("branch-news").textContent = `↓${next.news}`
  badge("changes", next.files.length)
  badge("more", next.waiting)
  showMore()
  const isOther = names => JSON.stringify(names.map(name => before?.[name])) !== JSON.stringify(names.map(name => next[name]))
  if (isOther(["files", "unpushed"])) showFiles()
  if (isOther(["files"])) changesCame()
  if (isOther(["branch"]) && known.issue) showIssue()
  enable()
  showTabs()
  showDoing()
  if (wantedChat) showWantedChat()
}

function badge(name, count) {
  const mark = document.querySelector(`[data-area=${name}] b`)
  mark.hidden = !count
  mark.textContent = count > 99 ? "99+" : count
}

function showFiles() {
  $("files").replaceChildren(...project.files.map(fileRow))
  $("no-changes").hidden = project.files.length > 0
  $("no-changes").textContent = project.problem ?? "Nothing has changed"
  const all = $("all-files"), number = chosen().length, total = project.files.length
  all.hidden = !total
  const own = project.files.filter(([file]) => !unchecked.has(file)).length
  all.setAttribute("aria-checked", own === total ? "true" : own ? "mixed" : "false")
  const chosenFiles = project.files.filter(([file]) => !unchecked.has(file)), sum = at => chosenFiles.reduce((all, file) => all + (file[at] ?? 0), 0), lines = make("span", "count")
  lines.append(...counts(sum(2), sum(3)))
  all.replaceChildren(make("i"), make("span", "", `${count(number, "file")} in the commit`), lines)
  const waiting = project.unpushed ?? [], many = waiting.length === 50 ? "50+" : waiting.length, shown = waiting.slice(0, 5)
  $("unpushed").replaceChildren(...(waiting.length ? [make("li", "group", `${many} ${waiting.length === 1 ? "commit" : "commits"} to push`), ...shown.map(one => {
    const row = line(one.subject, "", ago(one.date), () => openCommit(one), make("code", "", one.short))
    row.className = "commit"
    return row
  }), ...(waiting.length > shown.length ? [line("All commits", "", "", openLog)] : [])] : []))
  $("push").lastElementChild.textContent = waiting.length ? `Push ${many}` : "Push"
}

function fileRow([file, mark, added, removed]) {
  const row = make("li", file === shownChange() ? "shown" : ""), check = make("button", "check"), button = make("button"), what = make("span", "what")
  const parts = file.split("/"), name = parts.pop()
  check.setAttribute("role", "checkbox")
  check.setAttribute("aria-checked", !unchecked.has(file))
  check.setAttribute("aria-label", `${name} in the commit`)
  check.append(make("i"))
  check.onclick = () => {
    if (!unchecked.delete(file)) unchecked.add(file)
    showFiles()
    enable()
  }
  what.append(make("strong", "", name), make("span", "", parts.join("/")))
  const lines = make("span", "count")
  lines.append(...counts(added, removed))
  button.append(fileIcon(file), what, lines, markOf(mark))
  button.onclick = () => openChange(file, "changes")
  row.append(check, button)
  return row
}

const markOf = mark => make("span", `mark ${{ "!": "bad", "?": "new" }[mark] ?? mark}`, mark)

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
  try { await action() } catch (error) { note(error.message, "error") }
  isWorking = false
  enable()
}

async function commit() {
  const message = $("message").value
  await ask("commit", { paths: chosen(), message })
  if ($("message").value === message) $("message").value = ""
  note("Committed", "done")
}

async function push() {
  const plan = await ask("plan")
  if (!plan.commit) return note(plan.text, plan.text.startsWith("Nothing") ? "info" : "error")
  const what = plan.count ? `${plan.count} ${plan.count === 1 ? "commit" : "commits"} to ${plan.target}` : plan.target
  if (!await question("Push?", plan.isNew ? `${what}, a new branch there.` : `${what}.`, "Push", plan.commits)) return
  await ask("push", { commit: plan.commit })
  note("Pushed", "done")
}
$("commit").onclick = () => work(commit)
$("commit-push").onclick = () => work(async () => { await commit(); await push() })
$("push").onclick = () => work(push)

// One change

/// What the diff on screen is of: `path`, the question for it, and the files after it.
let change = null, isWhole = false, diffNumber = 0
const shownChange = () => { const place = shownStack().findLast(one => one.view === "diff"); return place?.of === "changes" ? place.path : null }

function changePlace(path, of, action, values, siblings) {
  const place = { view: "diff", key: `${of} ${path}`, of, path, siblings }
  place.fill = () => {
    change = { path, of, action, values, siblings }
    isWhole = false
    pick(null)
    showPath("diff", path)
    endLookFor("diff")
    $("diff-count").textContent = ""
    $("diff-rows").replaceChildren()
    $("diff-empty").hidden = true
    $("diff-scroll").scrollTop = 0
    showSiblings()
    loadDiff()
  }
  return place
}

function showPath(name, path) {
  const parts = path.split("/")
  $(`${name}-name`).textContent = parts.pop()
  $(`${name}-place`).textContent = parts.map(part => `${part}/`).join("")
}

/// The files beside the shown one, and which of them it is.
function showSiblings() {
  const files = change.siblings(), at = files.indexOf(change.path), bar = $("siblings"), [list, place] = bar.children, next = files[(at + 1) % files.length]
  bar.hidden = $("next").hidden = files.length < 2
  if (bar.hidden) return
  // Hundreds of names help nobody.
  const from = Math.max(0, at - 40), name = file => file.split("/").pop()
  list.replaceChildren(...files.slice(from, from + 80).map(file => {
    const button = press(name(file), "", () => goToSibling(file))
    button.toggleAttribute("aria-current", file === change.path)
    return button
  }))
  place.textContent = `${at + 1}/${files.length}`
  const shown = list.children[at - from]
  if (shown) list.scrollLeft = shown.offsetLeft - 40
  $("next").replaceChildren("Next file", make("small", "", name(next)))
}

function goToSibling(next) {
  const { of, action, values, siblings } = change
  open(changePlace(next, of, action, values, siblings), shownStack().at(-2).view)
}

const openChange = (path, after) => open(changePlace(path, "changes", "diff", {}, () => project.files.map(([file]) => file)), after)

function changesCame() {
  if (change?.of === "changes" && filled.diff) { showSiblings(); loadDiff(true) }
  codeChanged()
}

async function loadDiff(isAgain = false) {
  const number = ++diffNumber, mine = change
  let diff
  try { diff = await ask(mine.action, { ...mine.values, path: mine.path, whole: isWhole }) } catch (error) { diff = { message: error.message } }
  if (number !== diffNumber) return
  $("diff-empty").hidden = !diff.message
  $("diff-empty").textContent = diff.message ?? ""
  if (diff.message) return $("diff-rows").replaceChildren()
  $("diff-count").replaceChildren(...counts(diff.added, diff.removed))
  const place = $("diff-scroll").scrollTop
  mine.commit = diff.commit
  $("diff-rows").replaceChildren(...(diff.commit ? [make("p", "hint", "Tap a line to comment on it.")] : []), ...diff.rows.map(diffRow), ...moreRows(diff.more))
  showPicked()
  showTalks()
  $("diff-scroll").scrollTop = isAgain ? place : 0
  lookFor("diff", true)
}
const moreRows = count => count ? [make("p", "empty", `${count} more lines are only shown on the Mac`)] : []

function diffRow([kind, number, runs, takesComments]) {
  if (kind === "f") {
    const button = make("button", "", `${number} unchanged lines`)
    button.onclick = () => { isWhole = true; loadDiff(true) }
    return button
  }
  const row = make("div", kind)
  row.append(make("span", "", String(number)), codeOf(runs))
  row.dataset.line = lineKey(kind === "r", number)
  row.toggleAttribute("data-open", !!takesComments)
  return row
}

/// The parts of a line, colored.
function codeOf(runs) {
  const code = make("code")
  for (const run of runs) {
    if (typeof run === "string") { code.append(run); continue }
    const [text, look, isMarked] = run
    code.append(make(isMarked ? "mark" : "span", look ? `t${look}` : "", text))
  }
  return code
}

$("next").onclick = () => {
  const files = change.siblings(), next = files[(files.indexOf(change.path) + 1) % files.length]
  if (next) goToSibling(next); else back()
}
$("ask").onclick = () => toClaude(mention(change.path))

const mention = file => /\s/.test(file) ? `@"${file}" ` : `@${file} `

/// Nothing is sent: the person says what Claude should do with it.
function toClaude(text) {
  if (!isWide.matches) { area = "chat"; stacks.chat = [{ view: "chat" }] }
  setSide("chats")
  render()
  const field = $("text")
  field.value += (field.value && !/\s$/.test(field.value) ? " " : "") + text
  grow()
  field.focus()
  field.setSelectionRange(field.value.length, field.value.length)
}

// Chats and terminals

let tab = null
const drafts = new Map()
/// What stands there: the chats, the terminals of the Mac or the output of one script.
let side = "chats", script = null
const lastTab = {}
const tabs = () => side === "chats" ? (project?.chats ?? []).map(one => ({ ...one, isChat: true })) : side === "terminals" ? project?.terminals ?? [] : script?.tab ? [{ id: script.tab, title: script.name }] : []

function setSide(next, place) {
  const isOther = next !== side || next === "script" && place && place.script.tab !== script?.tab
  if (next === "script" && place) script = place.script
  if (isOther) {
    if (side !== "script") lastTab[side] = tab
    side = next
    if (project) {
      const all = tabs()
      select((all.find(one => one.id === lastTab[side]) ?? all[0])?.id ?? null)
      showTabs()
    }
  }
  $("side").hidden = side === "chats"
  $("tab-row").hidden = side === "script"
  $("side-name").textContent = side === "script" ? script.name : "Terminals"
  showScript()
}

/// Terminals and scripts stand where the chats do.
function showSide(next, values = {}) {
  if (isWide.matches) { setSide(next, values); showTabs() } else open({ view: "chat", side: next, ...values }, shownStack().at(-1).view)
}
const shownTab = () => tabs().find(one => one.id === tab)

function showTabs() {
  const all = tabs()
  if (!all.some(one => one.id === tab)) select((all.find(one => tab && one.was === tab) ?? all[0])?.id ?? null)
  const key = JSON.stringify([tab, all.map(one => [one.id, one.title, one.account, one.status?.is])])
  // Tabs that are made anew below a finger would lose the tap.
  if ($("tabs").shown !== key) $("tabs").replaceChildren(...all.map(one => {
    const part = $("tab").content.cloneNode(true).firstElementChild, [open, close] = part.children
    part.classList.toggle("shown", one.id === tab)
    open.append(...one.id !== tab && ["asks", "works"].includes(one.status?.is) ? [sign(one.status.is)] : [], make("span", "", one.title))
    open.setAttribute("aria-selected", one.id === tab)
    if (one.account) open.title = `${one.title}, ${one.account}`
    open.onclick = () => { select(one.id); showTabs() }
    close.onclick = () => closeTab(one)
    return part
  }))
  if ($("tabs").shown !== key) $("tabs").scrollLeft = ($("tabs").querySelector(".shown")?.offsetLeft ?? 0) - 40
  $("tabs").shown = key
  const one = shownTab()
  $("ended").hidden = !one?.problem
  $("ended").firstElementChild.textContent = one?.problem ?? ""
  showAccount(one)
  isChat = side === "chats"
  if ($("composer").hidden !== !one) { $("composer").hidden = !one; grow() }
  // Codex has no messages that could be read: its chat is its terminal, also when the page learns late what the chat runs.
  if (isChat && one?.tool === "codex" && !isRaw) showRaw(true)
  showMode()
  if (project) showDoing()
}

let isChat = true, isRaw = false
/// A chat is messages; its terminal is only shown when asked for, and keeps its size.
function showMode() {
  const isTalk = isChat && !isRaw
  $("talk").hidden = !isTalk
  $("screen").hidden = $("keys").hidden = isTalk
  $("screen").classList.toggle("fixed-size", isChat)
  $("raw").hidden = !(isChat && isRaw)
  const isCodex = isChat && shownTab()?.tool === "codex"
  $("raw").firstElementChild.textContent = isCodex ? "Codex in its terminal, as wide as on the Mac" : "Claude Code’s terminal, as wide as on the Mac"
  $("to-talk").hidden = isCodex
  $("question").hidden = !isTalk || !asked
  $("stop").hidden = !isTalk || !isBusy
  $("panel").hidden = !isTalk || !panel
  $("send-now").hidden = !isBusy || !!asked || !!panel || !sent.some(one => !one.outcome)
  $("picture").hidden = !isTalk || !!asked || !!panel
  showPictures()
  showSuggestion()
  showCommands()
  $("text").placeholder = !isChat ? "Type a command" : isTalk && panel ? "Type in this menu" : !isTalk || !asked ? "Message Claude" : asked.isFree ? "Answer in your own words" : "Answer the question first"
}

function select(id) {
  if (id === tab) return
  if (tab) drafts.set(tab, $("text").value)
  tab = id
  $("text").value = drafts.get(id) ?? ""
  grow()
  isChat = side === "chats"
  isRaw = isChat && tabs().find(one => one.id === id)?.tool === "codex"
  clearTalk()
  $("rows").replaceChildren()
  $("cursor").hidden = true
  if (id) attach(id); else ask("detach").catch(() => {})
}

function attach(id) {
  showMode()
  const { cols, rows } = measure()
  screen.cols = cols
  screen.height = rows
  attempt(ask("attach", { tab: id, cols, rows, terminal: isRaw }))
}

$("add").onclick = () => {
  const add = (action, values) => () => attempt(ask(action, values).then(id => { select(id); if (!isTouch.matches || action !== "newChat") $("text").focus() }))
  if (side === "terminals") return add("newTerminal")()
  const choices = [["New chat", add("newChat")], ["Continue last conversation", add("newChat", { continues: true })]]
  if (tab && isChat && !past && shownTab()?.tool !== "codex") choices.push(isRaw ? ["Show this chat as messages", () => showRaw(false)] : ["Show Claude Code’s terminal", () => showRaw(true)])
  choose(choices)
}

// The limits of a plan

// The Mac names them; an older one does not.
const limitName = limit => limit.name ?? (limit.kind === "session" ? "5 hours" : limit.group === "weekly" ? "7 days" : limit.kind.replaceAll("_", " ")) + (limit.scope ? `, ${limit.scope}` : "")
const limitLook = limit => limit.severity === "normal" ? "" : limit.severity === "warning" ? "warning" : "critical"

function resetTime(seconds) {
  const date = new Date(seconds * 1000), isToday = date.toDateString() === new Date().toDateString()
  return date.toLocaleString([], isToday ? { hour: "2-digit", minute: "2-digit" } : { weekday: "short", hour: "2-digit", minute: "2-digit" })
}

function usageOf(limits) {
  const box = make("span", "usage")
  for (const limit of limits) {
    const bar = make("i", limitLook(limit))
    bar.style.setProperty("--used", `${limit.percent}%`)
    box.append(make("em", "", limitName(limit).replace(" hours", " h").replace(" days", " d")), bar, make("em", "", `${limit.percent}%`))
  }
  return box
}

function showAccount(one) {
  const button = $("account"), limits = (one?.usage ?? []).filter(limit => !limit.scope && ["session", "weekly_all"].includes(limit.kind))
  if (!one) return
  const bars = make("i", "bars"), pressing = limits.find(limit => limitLook(limit)) ?? limits[0]
  bars.append(...limits.map(limit => { const bar = make("i", limitLook(limit)); bar.style.setProperty("--used", `${Math.max(6, limit.percent)}%`); return bar }))
  button.replaceChildren(make("span", "", one.account), ...limits.length ? [bars, make("em", limitLook(pressing), `${pressing.percent}%`)] : [])
  button.setAttribute("aria-label", `Claude account: ${one.account}. ${limits.map(limit => `${limitName(limit)}: ${limit.percent}% used`).join(", ")}`)
}

// The accounts, and the question before another one is used

const sheet = $("accounts")
const showSheet = (title, note, end, ...parts) => {
  $("accounts-end").textContent = end
  sheet.querySelector("strong").textContent = title
  sheet.querySelector("header span").textContent = note
  sheet.querySelector(".scroll").replaceChildren(...parts)
  if (!sheet.open) showDialog(sheet)
}
sheet.onclick = event => { if (event.target === sheet) sheet.close() }
$("accounts-end").onclick = () => sheet.close()
let sheetNumber = 0

/// The name of a limit, how much of it is used, and when it begins again.
function meter(limit) {
  const box = make("span", `meter ${limitLook(limit)}`), top = make("span"), bar = make("i")
  top.append(make("span", "", limitName(limit)), make("b", "", `${limit.percent}%`))
  bar.style.setProperty("--used", `${limit.percent}%`)
  box.append(top, bar)
  if (limit.resetsAt) box.append(make("small", "", `Resets ${resetTime(limit.resetsAt)}`))
  return box
}

function accountCard(chat, one, isLast) {
  const card = make(one.isCurrent ? "div" : "button", `account ${one.isCurrent ? "current" : ""}`), who = make("span", "who"), about = make("span")
  const login = one.login || (isLast ? "Login not known" : "Asking who is logged in…")
  about.append(make("strong", "", one.name), make("span", "", one.tool === "codex" ? `Codex: ${login}` : login))
  who.append(make("i", "letter", [...one.name][0]?.toUpperCase()), about, make("em", "", one.isCurrent ? "In use" : "Switch"))
  card.append(who)
  if (one.usage.length) {
    const meters = make("span", "meters")
    meters.append(...one.usage.map(meter))
    card.append(meters)
  }
  if (!one.isCurrent) card.onclick = () => changeAccount(chat, one)
  return card
}

$("account").onclick = async () => {
  const chat = tab, number = ++sheetNumber
  const show = (all, isLast) => showSheet("Accounts", isLast ? "For this chat" : "Asking how much is used…", "Done", ...all.toSorted((a, b) => b.isCurrent - a.isCurrent).map(one => accountCard(chat, one, isLast)))
  try {
    show(await ask("accounts", { tab: chat }))
    for (const asks of ["login", "usage"]) {
      const all = await ask("accounts", { tab: chat, asks })
      while (isPressing) await new Promise(resolve => setTimeout(resolve, 100))
      // Closed, or at the question by now.
      if (!sheet.open || number !== sheetNumber) return
      show(all, asks === "usage")
    }
  } catch (error) { note(error.message, "error") }
}

/// Asks what becomes of the conversation, as the Mac does.
async function changeAccount(chat, one) {
  $("note").classList.remove("on")
  const number = ++sheetNumber
  const way = (picture, title, detail, handsOver, look = "") => {
    const button = make("button", `way ${look}`), what = make("span")
    what.append(make("strong", "", title), make("span", "", detail))
    button.append(icon(picture), what)
    button.onclick = () => {
      sheet.close()
      attempt(ask("useAccount", { tab: chat, account: one.id, handsOver }).then(id => { if (side === "chats") select(id) }))
    }
    return button
  }
  try {
    const { title, text, handOver } = await ask("accountChange", { tab: chat, account: one.id })
    if (!sheet.open || number !== sheetNumber) return
    showSheet(title, one.login, "Cancel", ...(handOver
      ? [way("chat", "Continue this conversation", handOver, true, "first"), way("plus", "New chat", `This one stays open with its account. ${text}`, false)]
      : [way("check", "Switch", text, false, "first")]))
  } catch (error) { note(error.message, "error") }
}

async function closeTab(one) {
  if (one.isChat && !await question(`Close “${one.title}”?`, "This ends Claude Code in this tab, on the Mac too. The conversation is kept.", "Close")) return
  try {
    if (await ask("close", { tab: one.id }) === "busy" && await question(`Close “${one.title}”?`, "A command is still running in it. Closing the terminal stops it.", "Close")) await ask("close", { tab: one.id, isSure: true })
  } catch (error) { note(error.message, "error") }
}
$("again").onclick = () => attempt(ask("again", { tab }))

// A chat as messages

let items = [], asked = null, panel = null, suggestion = null, isBusy = false, sent = [], isTalkAtEnd = true, past = null
$("talk").onscroll = () => { const box = $("talk"); isTalkAtEnd = box.scrollHeight - box.scrollTop - box.clientHeight < 60 }
const toLatest = () => { $("talk").scrollTop = $("talk").scrollHeight }
new ResizeObserver(() => { if (isTalkAtEnd) toLatest() }).observe($("talk"))

function clearTalk() {
  items = []
  sent = []
  asked = null
  panel = null
  suggestion = null
  showPast(null)
  isBusy = false
  isTalkAtEnd = true
  $("messages").replaceChildren()
  $("pending").replaceChildren()
  $("hint").hidden = true
  $("working").hidden = true
}

/// A chat begins with a new conversation or an earlier one of the project. A message begins a new one, too.
function showPast(next) {
  const box = $("past"), key = JSON.stringify(next)
  past = next
  box.hidden = !next
  if (box.shown === key) return
  box.shown = key
  const begin = (chat, resume) => () => attempt(ask("begin", { tab: chat, resume }))
  box.replaceChildren(...next ? [line("New chat", "Or write a message below", null, begin(tab, null), icon("plus")), make("li", "group", "Earlier conversations"),
    ...next.map(one => line(one.title, one.branch, ago(one.date), begin(tab, one.id)))] : [])
}

function showRaw(isOn) {
  isRaw = isOn
  clearTalk()
  $("rows").replaceChildren()
  screen.lines.clear()
  attach(tab)
}
$("to-terminal").onclick = () => showRaw(true)
$("to-talk").onclick = () => showRaw(false)

const plain = text => text.replace(/\s+/g, " ").trim()

function talk(next) {
  const box = $("messages"), wasBusy = isBusy
  if (next.items) {
    const open = [...box.children].slice(next.from).map(one => one.querySelector("details")?.open)
    while (box.children.length > next.from) box.lastChild.remove()
    items = [...items.slice(0, next.from), ...next.items]
    next.items.forEach((item, index) => {
      const row = message(item)
      if (open[index]) { const details = row.querySelector("details"); if (details) details.open = true }
      box.append(row)
    })
    const said = next.items.filter(item => item.kind === "you").map(item => plain(item.text))
    sent = sent.filter(one => !said.includes(plain(one.text)) && !(one.outcome && next.items.length))
  }
  if (past || next.past) { showPast(next.past ?? null); isTalkAtEnd = !past }
  isBusy = next.isWorking
  if (wasBusy && !isBusy) sent = []
  const isNewQuestion = next.question && next.question.number !== asked?.number
  asked = next.question ?? null
  suggestion = next.suggestion ?? null
  if (panel !== (next.panel ?? null)) {
    panel = next.panel ?? null
    $("panel").firstElementChild.textContent = panel ?? ""
  }
  showSent()
  $("working").hidden = !isBusy
  if (project) showDoing()
  $("hint").hidden = !!past || items.length > 0 || sent.length > 0 || isBusy || !!asked || !!panel
  $("hint").textContent = next.isStarting ? "Starting Claude Code" : "Nothing said yet"
  if (isNewQuestion) showQuestion()
  showMode()
  if (isTalkAtEnd || isNewQuestion) toLatest()
}

function showSent() {
  $("send-now").hidden = !isBusy || !!asked || !!panel || !sent.some(one => !one.outcome)
  $("pending").replaceChildren(...sent.flatMap(one => {
    const row = message({ kind: "you", text: one.text, images: one.images, pictures: one.pictures })
    row.classList.toggle("done", !!one.outcome)
    return one.outcome ? [row, message({ kind: "note", text: one.outcome })] : [row]
  }))
}

function showQuestion() {
  const card = $("question"), title = card.querySelector("h2"), text = card.querySelector("pre"), more = card.querySelector("p")
  const lines = asked.text.split("\n"), last = lines.at(-1).trim(), isAsked = last.endsWith("?"), body = isAsked ? lines.slice(0, -1) : lines
  const inset = Math.min(...body.filter(line => line.trim()).map(line => line.search(/\S/)))
  title.textContent = asked.command ? "Run this command?" : isAsked ? last : "Claude asks"
  text.textContent = asked.command ? asked.command.slice(0, Math.max(1, asked.command.length - 1)).join("\n") : body.map(line => line.slice(inset)).join("\n").trim()
  text.hidden = !text.textContent
  more.textContent = asked.command?.length > 1 ? asked.command.at(-1) : ""
  more.hidden = !more.textContent
  $("answers").replaceChildren(...asked.answers.map(answer => {
    const button = make("button"), what = make("span", "", answer.title)
    if (answer.detail) what.append(make("small", "", answer.detail))
    button.append(make("kbd", "", String(answer.number)), what)
    button.onclick = () => reply(answer.number)
    return button
  }))
  text.scrollTop = 0
}
const reply = answer => attempt(ask("answer", { question: asked.number, answer }))
$("refuse").onclick = () => reply(null)
$("stop").onclick = () => tell({ do: "key", text: "\x1b" })

function message(item) {
  const row = make("div", item.kind)
  if (item.kind === "you") {
    row.append(make("p", "", item.text || (item.images ? "" : " ")))
    if (item.pictures) {
      if (!item.text) row.replaceChildren()
      row.append(strip(item.pictures))
    } else if (item.images) row.firstChild.append(make("small", "", item.images === 1 ? "1 picture" : `${item.images} pictures`))
  } else if (item.kind === "note") {
    row.classList.toggle("bad", !!item.isProblem)
    if (item.text.includes("\n")) row.append(make("div", "output", item.text)); else row.textContent = item.text
  } else if (item.kind === "claude") row.append(...item.blocks.map(block), ...item.pictures ? [strip(item.pictures)] : [])
  else if (item.kind === "pictures") row.append(strip(item.pictures))
  else if (item.kind === "tools") {
    // The last ones say where it is.
    const early = item.calls.length > 6 ? item.calls.slice(0, -4) : []
    if (early.length) {
      const details = make("details"), summary = make("summary", early.some(call => call.state === "failed") ? "bad" : "", `${early.length} earlier steps`)
      details.append(summary, ...early.flatMap(callRows))
      row.append(details)
    }
    row.append(...item.calls.slice(early.length).flatMap(callRows))
  }
  return row
}

// Pictures of a chat stay on the Mac until they are on screen

const shots = new Map()
const shotWatcher = new IntersectionObserver(all => {
  for (const { target, isIntersecting } of all) if (isIntersecting) { shotWatcher.unobserve(target); target.load() }
}, { rootMargin: "300px" })

/// Its address once it is here; a promise of it before.
function shot(id, isLarge = false) {
  const key = `${isLarge} ${id}`
  if (!shots.has(key)) {
    if (shots.size > 60) shots.delete(shots.keys().next().value)
    const coming = ask("chatPicture", { picture: id, isLarge })
    shots.set(key, coming)
    coming.then(data => { if (shots.has(key)) shots.set(key, data) }, () => shots.delete(key))
  }
  return shots.get(key)
}

function strip(all) {
  const box = make("div", "shots")
  box.append(...all.map(one => {
    const button = make("button"), image = make("img")
    button.setAttribute("aria-label", `Open ${one.title || "the picture"}`)
    image.alt = ""
    button.append(image)
    button.onclick = () => openShot(one, image.src)
    const has = one.look ?? shots.get(`false ${one.id}`)
    if (typeof has === "string") image.src = has
    else {
      button.className = "coming"
      button.load = async () => {
        try { image.src = await shot(one.id); button.className = "" } catch (error) { button.replaceWith(make("p", "", error.message)) }
      }
      shotWatcher.observe(button)
    }
    return button
  }))
  return box
}

async function openShot(one, small) {
  const viewer = $("viewer"), image = viewer.querySelector("img")
  viewer.shown = one
  viewer.querySelector("strong").textContent = one.title || "Picture"
  zoom.reset()
  if (small) image.src = small; else image.removeAttribute("src")
  showDialog(viewer)
  zoom.fit()
  if (one.look) return
  try {
    const large = await shot(one.id, true)
    if (viewer.shown === one) image.src = large
  } catch (error) { if (viewer.shown === one) { viewer.close(); note(error.message, "error") } }
}
$("viewer-end").onclick = () => $("viewer").close()
$("viewer").onclose = () => { $("viewer").shown = null; $("viewer").querySelector("img").removeAttribute("src") }

/// Moves and enlarges the picture alone: the browser's own zoom would take the whole page along.
const zoom = (() => {
  const box = $("viewer").querySelector(".scroll"), image = box.querySelector("img"), fingers = new Map()
  let x = 0, y = 0, scale = 1, width = 0, height = 0, isTap = false
  const actual = () => width ? image.naturalWidth / width : 1
  const place = isSmooth => {
    const within = (at, size, room) => size <= room ? (room - size) / 2 : Math.min(0, Math.max(room - size, at))
    x = within(x, width * scale, box.clientWidth)
    y = within(y, height * scale, box.clientHeight)
    image.classList.toggle("smooth", !!isSmooth)
    image.classList.toggle("large", scale > 1)
    image.style.transform = `translate(${x}px, ${y}px) scale(${scale})`
  }
  /// What is below `from` goes to `to`; both in the box.
  const change = (by, from, to = from, isSmooth = false) => {
    const next = Math.min(Math.max(4, actual() * 2), Math.max(1, scale * by))
    x = to.x - (from.x - x) * next / scale
    y = to.y - (from.y - y) * next / scale
    scale = next
    place(isSmooth)
  }
  const fit = () => {
    if (!image.naturalWidth || !box.clientWidth) return
    // Up to twice its size, so that the small picture and the large one after it fill the same place.
    const by = Math.min(box.clientWidth / image.naturalWidth, box.clientHeight / image.naturalHeight, 2)
    width = image.naturalWidth * by
    height = image.naturalHeight * by
    image.style.width = `${width}px`
    image.style.height = `${height}px`
    image.style.visibility = ""
    place()
  }
  const at = event => { const edge = box.getBoundingClientRect(); return { x: event.clientX - edge.left, y: event.clientY - edge.top } }
  const middle = () => {
    const [a, b = a] = [...fingers.values()]
    return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, apart: Math.hypot(a.x - b.x, a.y - b.y) }
  }
  let start = null
  box.onpointerdown = event => {
    if (event.button || fingers.size === 2) return
    fingers.set(event.pointerId, at(event))
    box.setPointerCapture(event.pointerId)
    isTap = fingers.size === 1
    start = at(event)
  }
  box.onpointermove = event => {
    if (!fingers.has(event.pointerId)) return
    const before = middle(), now = at(event)
    if (isTap && Math.hypot(now.x - start.x, now.y - start.y) < 8) return
    isTap = false
    fingers.set(event.pointerId, now)
    const after = middle()
    change(before.apart && after.apart ? after.apart / before.apart : 1, before, after)
  }
  box.onpointerup = event => {
    if (!fingers.delete(event.pointerId) || !isTap) return
    isTap = false
    change(scale > 1 ? 1 / scale : Math.max(2, actual()), at(event), at(event), true)
  }
  box.onpointercancel = event => { fingers.delete(event.pointerId); isTap = false }
  box.onwheel = event => {
    event.preventDefault()
    if (event.ctrlKey) return change(Math.exp(-event.deltaY / 100), at(event))
    x -= event.deltaX
    y -= event.deltaY
    place()
  }
  image.onload = fit
  new ResizeObserver(fit).observe(box)
  return { fit, reset: () => { fingers.clear(); x = y = 0; scale = 1; image.style.visibility = "hidden" } }
})()

const callRows = call => call.pictures ? [callRow(call), strip(call.pictures)] : [callRow(call)]

/// What was done, with what, and what came of it.
function callRow(call) {
  const row = make(call.path ? "button" : "div", `call ${call.state}`), what = make("code"), end = make("span", "count"), parts = /^[^\s“]+\/[^\s/]+$/.test(call.what) && call.what.split("/")
  if (parts) what.append(make("span", "", parts.slice(0, -1).join("/") + "/"), make("b", "", parts.at(-1))); else what.append(make("b", "", call.what))
  end.append(...counts(call.added, call.removed), call.state === "failed" ? "Failed" : call.note ?? "")
  row.append(make("i"), make("span", "", call.verb), what, end)
  row.title = call.title
  if (call.path) row.onclick = () => showChange(call.path)
  return row
}

function showChange(file) {
  if (!project.files.some(([one]) => one === file)) return openFile(file)
  if (isWide.matches) { area = lastArea = "changes"; stacks.changes = [{ view: "changes" }] }
  openChange(file, isWide.matches ? "changes" : "chat")
}

const styles = [[1, "em"], [2, "strong"], [4, "s"], [8, "code"]]
function inline(pieces) {
  return pieces.map(one => {
    if (typeof one === "string") return one
    const [text, style, address] = one
    const styled = styles.filter(([bit]) => style & bit).reverse().reduce((inner, [, tag]) => { const outer = make(tag); outer.append(inner); return outer }, text)
    if (address) {
      if (!/^(https?|mailto):/i.test(address)) return styled
      const link = make("a")
      link.append(styled)
      link.href = address
      link.target = "_blank"
      link.rel = "noopener noreferrer"
      return link
    }
    return styled
  })
}

function codeBlock({ text, language = "" }) {
  const box = make("div", "block"), bar = make("div", "bar"), copy = make("button", "bare", "Copy"), pre = make("pre")
  const whole = text.map(run => typeof run === "string" ? run : run[0]).join("")
  copy.onclick = async () => {
    try { await navigator.clipboard.writeText(whole) } catch { return note("The browser did not allow copying", "error") }
    copy.textContent = "Copied"
    setTimeout(() => copy.textContent = "Copy", 1500)
  }
  bar.append(make("span", "", language), copy)
  pre.append(/^(diff|patch)$/i.test(language) ? changesOf(whole) : codeOf(text))
  box.append(bar, pre)
  return box
}

function changesOf(text) {
  const code = make("code")
  text.split("\n").forEach((line, index) => code.append(index ? "\n" : "", make("span", { "+": "plus", "-": "minus", "@": "t4" }[line[0]] ?? "", line)))
  return code
}

function block(one) {
  let element
  if (one.is === "code") element = codeBlock(one)
  else if (one.is === "rule") element = make("hr")
  else if (one.is === "table") {
    element = make("div", "table")
    const table = make("table"), line = (cells, tag) => { const row = make("tr"); row.append(...cells.map((cell, index) => { const box = make(tag, one.align?.[index]); box.append(...inline(cell)); return box })); return row }
    table.append(line(one.header, "th"), ...one.rows.map(cells => line(cells, "td")))
    element.append(table)
  } else {
    element = make(one.is === "h" ? "h3" : "p", one.is === "li" ? `item in${Math.min(4, one.depth)}` : "")
    if (one.is === "h") {
      element.classList.add(`h${one.level}`)
      element.setAttribute("aria-level", one.level)
    }
    if (one.is === "li") {
      const marker = make("span", "", "task" in one ? "" : one.marker)
      if ("task" in one) {
        const box = make("i", `task ${one.task ? "on" : ""}`)
        box.setAttribute("role", "img")
        box.setAttribute("aria-label", one.task ? "Done" : "Not done")
        marker.append(box)
      }
      element.append(marker)
    }
    const text = make("span")
    text.append(...inline(one.text))
    element.append(text)
  }
  if (one.in) element.classList.add(`inside${Math.min(4, one.in)}`)
  if (one.quote) element.classList.add("quote")
  for (let depth = 1; depth < Math.min(4, one.quote ?? 0); depth++) {
    const outer = make("div", "quote")
    outer.append(element)
    element = outer
  }
  return element
}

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
  if (!tab || isChat || !$("screen").clientWidth) return
  const { cols, rows } = measure()
  if (cols === screen.cols && (rows === screen.height || isTouch.matches && rows < screen.height)) return
  screen.cols = cols
  screen.height = rows
  tell({ do: "size", cols, rows })
}
let fitTimer = 0
new ResizeObserver(() => { clearTimeout(fitTimer); fitTimer = setTimeout(fit, 120); if (isAtEnd) toEnd() }).observe($("screen"))
let tallest = 0, widest = 0
visualViewport?.addEventListener("resize", () => {
  if (widest !== innerWidth) [widest, tallest] = [innerWidth, 0]
  // Two fingers make it smaller too, and only the keyboard counts.
  const height = Math.round(visualViewport.height * visualViewport.scale), isEnlarged = visualViewport.scale > 1.01
  tallest = Math.max(tallest, height)
  document.body.style.height = isTouch.matches ? `${height}px` : ""
  // The keyboard leaves no room for the tabs.
  document.body.classList.toggle("typing", isTouch.matches && height < tallest - 140)
  if (!isEnlarged) scrollTo(0, 0)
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
  // As tall as on the Mac, it ends in empty rows.
  let isEmpty = isChat
  for (const line of [...box.children].reverse()) line.hidden = isEmpty = isEmpty && !line.textContent.trim()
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
  // Hidden it has no height to go by.
  if (!field.offsetParent) return
  field.style.height = "auto"
  field.style.height = `${Math.min(140, field.scrollHeight + 2)}px`
}
$("text").oninput = () => { grow(); showSuggestion(); showCommands() }

// The commands of Claude Code, as its terminal lists them after a slash

let commands = [], commandsOf = null, shownCommands = [], markedCommand = 0

async function loadCommands() {
  const chat = tab
  commandsOf = chat
  try {
    const all = await ask("commands", { tab: chat })
    if (tab !== chat) return
    commands = all.map(([name, hint, detail]) => ({ name, hint, detail, plain: bare(name) }))
    showCommands()
  } catch { commandsOf = null }
}

const bare = name => name.toLowerCase().replace(/[:_-]/g, "")

function matching(text) {
  const word = bare(text)
  const rank = one => one.plain.startsWith(word) ? 0 : one.name.split(":").some(part => bare(part).startsWith(word)) ? 1 : one.plain.includes(word) ? 2 : 3
  return commands.map(one => [rank(one), one]).filter(([place]) => place < 3).sort(([one], [other]) => one - other).map(([, one]) => one)
}

function showCommands() {
  const text = $("text").value, isTalk = isChat && !isRaw && !asked && !panel, list = $("commands")
  $("slash").hidden = !isTalk || !!text && !text.startsWith("/")
  const typed = isTalk && text.match(/^\/(\S*)(\s*)$/)
  if (!typed) { list.hidden = true; commandsOf = null; shownCommands = []; return }
  if (commandsOf !== tab) loadCommands()
  // With a space after it the command is chosen, and only what can follow is of interest.
  const next = typed[2] ? commands.filter(one => one.name === typed[1] && one.hint) : matching(typed[1])
  if (next.map(one => one.name).join() !== shownCommands.map(one => one.name).join()) { markedCommand = 0; list.scrollTop = 0 }
  shownCommands = next
  list.hidden = !next.length
  // A row that is made anew below a finger would lose the tap.
  const key = JSON.stringify([markedCommand, typed[2], next])
  if (list.shown === key) return
  list.shown = key
  list.replaceChildren(...next.map((one, index) => {
    const row = make("li"), button = make("button")
    row.setAttribute("role", "option")
    row.setAttribute("aria-selected", !isTouch.matches && !typed[2] && index === markedCommand)
    button.append(make("strong", "", `/${one.name}`))
    if (one.hint) button.append(make("i", "", one.hint))
    if (one.detail) button.append(make("span", "", one.detail))
    button.onclick = () => takeCommand(one)
    row.append(button)
    return row
  }))
}

/// Nothing is sent yet: a tap can go astray, and some commands begin anew.
function takeCommand(one) {
  $("text").value = `/${one.name} `
  grow()
  showCommands()
  $("text").focus()
}
// The keyboard of a phone stays as it is.
for (const id of ["slash", "panel-keys"]) $(id).onpointerdown = event => event.preventDefault()
$("slash").onclick = () => {
  $("text").value = $("text").value ? "" : "/"
  grow()
  showCommands()
  $("text").focus()
}

/// True when the key was for the list.
function keyInCommands(event) {
  if ($("commands").hidden || /\s$/.test($("text").value)) return false
  const step = { ArrowDown: 1, ArrowUp: -1 }[event.key], one = shownCommands[markedCommand]
  if (step) {
    markedCommand = (markedCommand + step + shownCommands.length) % shownCommands.length
    showCommands()
    $("commands").children[markedCommand].scrollIntoView({ block: "nearest" })
  } else if (event.key === "Tab" || event.key === "Enter" && $("text").value !== `/${one.name}`) takeCommand(one)
  else return false
  return true
}
new ResizeObserver(grow).observe($("composer"))
$("text").addEventListener("beforeinput", event => {
  if (!hasCtrl || !event.data) return
  const code = control(event.data)
  event.preventDefault()
  setCtrl(false)
  if (code) tell({ do: "key", text: code })
})
$("text").onkeydown = event => {
  if (!event.isComposing && !event.shiftKey && !isTouch.matches && keyInCommands(event)) return event.preventDefault()
  if (event.key !== "Enter" || event.isComposing || event.shiftKey) return
  if (isTouch.matches && shownTab()?.isChat) return
  event.preventDefault()
  $("composer").requestSubmit()
}

/// Some commands leave nothing in the conversation: what they said is only on the screen.
async function seeOutcome(one, chat) {
  if (tab !== chat || isRaw || isBusy || asked || panel || !sent.includes(one)) return
  try {
    const { text, hasField } = await ask("outcome", { tab: chat, text: one.text })
    if (tab !== chat || isRaw || isBusy || asked || panel || !sent.includes(one)) return
    if (text) { one.outcome = text; showSent(); toLatest() } else if (!hasField) showRaw(true)
  } catch {}
}

// Pictures go to the Mac when they are added, so that sending does not wait for them

const picturesOf = new Map(), longestSide = 1568, largestPicture = 2_000_000

function showPictures() {
  const box = $("pictures"), all = picturesOf.get(tab) ?? []
  box.hidden = $("picture").hidden || !all.length
  if (box.shown === all && box.children.length === all.length) return
  box.shown = all
  box.replaceChildren(...all.map(one => {
    const button = make("button", one.name ? "" : "coming"), picture = make("img")
    button.type = "button"
    button.setAttribute("aria-label", "Remove the picture")
    picture.alt = ""
    picture.src = one.look
    one.button = button
    button.append(picture, make("span", "", "×"))
    button.onclick = () => setPictures(one.chat, picturesOf.get(one.chat).filter(other => other !== one))
    return button
  }))
}

function setPictures(chat, all) {
  picturesOf.set(chat, all)
  showPictures()
}

/// As small as Claude looks at it anyway, and in a format that it takes.
async function shrink(file) {
  const picture = await createImageBitmap(file), scale = Math.min(1, longestSide / Math.max(picture.width, picture.height)), canvas = make("canvas")
  canvas.width = Math.max(1, Math.round(picture.width * scale))
  canvas.height = Math.max(1, Math.round(picture.height * scale))
  const pen = canvas.getContext("2d"), draw = () => pen.drawImage(picture, 0, 0, canvas.width, canvas.height)
  draw()
  const blob = (type, quality) => new Promise(resolve => canvas.toBlob(resolve, type, quality))
  let small = await blob("image/png")
  if (!small || small.size > largestPicture) {
    pen.fillStyle = "#fff"
    pen.fillRect(0, 0, canvas.width, canvas.height)
    draw()
    small = await blob("image/jpeg", .85)
  }
  picture.close()
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(reader.result)
    reader.onerror = () => reject(reader.error)
    reader.readAsDataURL(small)
  })
}

async function addPictures(files) {
  const chat = tab
  for (const file of files) {
    let look
    try { look = await shrink(file) } catch { note("This picture could not be read", "error"); continue }
    const one = { chat, look }
    one.coming = ask("picture", { data: look.slice(look.indexOf(",") + 1) }).then(name => { one.name = name; one.button?.classList.remove("coming") })
    one.coming.catch(error => { note(error.message, "error"); setPictures(chat, (picturesOf.get(chat) ?? []).filter(other => other !== one)) })
    setPictures(chat, [...picturesOf.get(chat) ?? [], one])
  }
}

async function pastePicture() {
  try {
    const files = []
    for (const item of await navigator.clipboard.read()) {
      const type = item.types.find(one => one.startsWith("image/"))
      if (type) files.push(await item.getType(type))
    }
    if (files.length) addPictures(files); else note("There is no picture to paste")
  } catch { note("The browser did not allow pasting", "error") }
}

$("picker").onchange = () => { addPictures([...$("picker").files]); $("picker").value = "" }
$("picture").onclick = () => {
  const pick = () => $("picker").click()
  if (navigator.clipboard?.read) choose([["Paste picture", pastePicture], ["Choose pictures", pick]]); else pick()
}
$("text").addEventListener("paste", event => {
  const files = [...event.clipboardData.files].filter(file => file.type.startsWith("image/"))
  if (!files.length || $("picture").hidden) return
  event.preventDefault()
  addPictures(files)
})

$("send-now").onclick = () => attempt(ask("sendNow"))

/// What Claude Code suggests to say next. A tap takes it into the field, the arrow sends it as it is.
function showSuggestion() {
  const box = $("suggestion")
  box.hidden = !suggestion || !isChat || isRaw || isBusy || !!asked || !!panel || sent.length > 0 || !!$("text").value.trim()
  box.querySelector("span").textContent = suggestion ?? ""
}
$("use-suggestion").onclick = () => {
  const field = $("text")
  field.value = suggestion
  field.oninput()
  field.focus()
  field.setSelectionRange(field.value.length, field.value.length)
}
$("send-suggestion").onclick = () => {
  $("text").value = suggestion
  $("text").oninput()
  $("composer").requestSubmit()
}

let isSending = false
$("composer").onsubmit = async event => {
  event.preventDefault()
  const field = $("text"), text = field.value, to = tab
  if (isSending || !to) return
  const pictures = isChat && !isRaw && !asked && !panel ? picturesOf.get(to) ?? [] : []
  if (!text.trim() && !pictures.length) return
  if (isChat && !isRaw && panel) {
    tell({ do: "key", text })
    field.value = ""
    return grow()
  }
  isSending = true
  isAtEnd = isTalkAtEnd = true
  try {
    await Promise.all(pictures.map(one => one.coming))
    if (tab !== to) { isSending = false; return }
    if (await ask("send", { text, pictures: pictures.map(one => one.name) })) {
      if (pictures.length) setPictures(to, (picturesOf.get(to) ?? []).filter(one => !pictures.includes(one)))
      if (tab === to && field.value === text) { field.value = ""; showCommands(); showSuggestion() }
      drafts.delete(to)
      grow()
      if (isChat && !isRaw && tab === to) {
        const one = { text, images: pictures.length, pictures: pictures.length ? pictures.map(one => ({ look: one.look })) : undefined }
        if (!items.slice(-3).some(item => item.kind === "you" && plain(item.text) === plain(text))) sent.push(one)
        showSent()
        showSuggestion()
        toLatest()
        if (/^\/[a-z][\w:-]*(\s|$)/i.test(text)) setTimeout(() => seeOutcome(one, to), 1500)
        // Some commands leave nothing in the conversation.
        setTimeout(() => { if (!isBusy && sent.includes(one)) { sent = sent.filter(other => other !== one || other.outcome); showSent() } }, 8000)
      }
    } else note(isRaw ? `${shownTab()?.tool === "codex" ? "Codex" : "Claude Code"} did not take the text. Is it asking something? Answer with the keys first.` : "Claude Code did not take the text. Answer its question first, or look at its terminal with +.", "error")
  } catch (error) { note(error.message, "error") }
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
