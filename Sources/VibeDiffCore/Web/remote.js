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
function note(text) {
  $("note").textContent = text
  $("note").classList.add("on")
  clearTimeout(noteTimer)
  noteTimer = setTimeout(() => $("note").classList.remove("on"), Math.min(12000, 2500 + text.length * 40))
}
$("note").onclick = () => $("note").classList.remove("on")
const attempt = work => work.catch(error => note(error.message))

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
    dialog.showModal()
  })
}

function choose(choices) {
  const menu = $("menu")
  menu.querySelector("ul").replaceChildren(...choices.map(([title, work, detail]) => {
    if (!work) return make("li", "group", title)
    const item = make("li"), button = make("button", "", title)
    if (detail) button.append(make("span", "", detail))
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
  look.told = null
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
  // A page that was loaded again knows the project, but no places in it.
  if (path !== next || !stacks[area]) {
    project = null
    unchecked.clear()
    checkedOthers.clear()
    tab = null
    $("message").value = ""
    $("rows").replaceChildren()
    clearTalk()
    $("tabs").replaceChildren()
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
    note(error.message)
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
  if (shown.some(one => one.view === "chat")) { if (isUnseen && tab) attach(tab); fit(); toEnd(); if (isTalkAtEnd) toLatest() }
  if (shown.some(one => one.view === "code")) showCode()
  if (project) showFiles()
  tellLook(shown, stack)
}

// The changes

const unchecked = new Set(), checkedOthers = new Set()
let isWorking = false

const isChecked = (file, isOther) => isOther ? checkedOthers.has(file) : !unchecked.has(file)
const chosen = () => [...project.files.filter(([file]) => isChecked(file, false)), ...project.others.filter(([file]) => isChecked(file, true))].map(([file]) => file)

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
  if (JSON.stringify([before?.files, before?.others]) !== JSON.stringify([next.files, next.others])) {
    showFiles()
    changesCame()
  }
  enable()
  showTabs()
}

function badge(name, count) {
  const mark = document.querySelector(`[data-area=${name}] b`)
  mark.hidden = !count
  mark.textContent = count > 99 ? "99+" : count
}

function showFiles() {
  const rows = [...project.files.map(file => fileRow(file, false))]
  if (project.others.length) {
    rows.push(make("li", "group", "Not in git yet"), ...project.others.map(file => fileRow(file, true)))
  }
  $("files").replaceChildren(...rows)
  $("no-changes").hidden = rows.length > 0
  $("no-changes").textContent = project.problem ?? "Nothing has changed"
  const all = $("all-files"), number = chosen().length, total = project.files.length
  all.hidden = !total
  const own = project.files.filter(([file]) => !unchecked.has(file)).length
  all.setAttribute("aria-checked", own === total ? "true" : own ? "mixed" : "false")
  all.replaceChildren(make("i"), make("span", "", `${number} ${number === 1 ? "file" : "files"} in the commit`))
}

function fileRow([file, mark], isOther) {
  const row = make("li", file === shownChange() ? "shown" : ""), check = make("button", "check"), button = make("button"), what = make("span", "what")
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
  button.append(fileIcon(file), what, markOf(mark))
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

/// What the diff on screen is of: `path`, the question for it, and the files after it.
let change = null, isWhole = false, diffNumber = 0
const shownChange = () => { const place = shownStack().findLast(one => one.view === "diff"); return place?.of === "changes" ? place.path : null }

function changePlace(path, of, action, values, siblings) {
  const place = { view: "diff", key: `${of} ${path}`, of, path, siblings }
  place.fill = () => {
    change = { path, of, action, values, siblings }
    isWhole = false
    showPath("diff", path)
    endLookFor("diff")
    $("diff-count").textContent = ""
    $("diff-rows").replaceChildren()
    $("diff-empty").hidden = true
    $("diff-scroll").scrollTop = 0
    $("next").hidden = siblings().length < 2
    loadDiff()
  }
  return place
}

function showPath(name, path) {
  const parts = path.split("/")
  $(`${name}-name`).textContent = parts.pop()
  $(`${name}-place`).textContent = parts.join("/")
}

const openChange = (path, after) => open(changePlace(path, "changes", "diff", {}, () => [...project.files, ...project.others].map(([file]) => file)), after)

function changesCame() {
  if (change?.of === "changes" && filled.diff) loadDiff(true)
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
  $("diff-count").replaceChildren(make("span", "plus", `+${diff.added} `), make("span", "minus", `−${diff.removed}`))
  const place = $("diff-scroll").scrollTop
  $("diff-rows").replaceChildren(...diff.rows.map(diffRow), ...moreRows(diff.more))
  $("diff-scroll").scrollTop = isAgain ? place : 0
  lookFor("diff", true)
}
const moreRows = count => count ? [make("p", "empty", `${count} more lines are only shown on the Mac`)] : []

function diffRow([kind, number, runs]) {
  if (kind === "f") {
    const button = make("button", "", `${number} unchanged lines`)
    button.onclick = () => { isWhole = true; loadDiff(true) }
    return button
  }
  const row = make("div", kind)
  row.append(make("span", "", String(number)), codeOf(runs))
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
  const files = change.siblings(), next = files[(files.indexOf(change.path) + 1) % files.length], { of, action, values, siblings } = change
  if (!next) return back()
  open(changePlace(next, of, action, values, siblings), shownStack().at(-2).view)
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
  if (isOurs) passOn()
}

// Chats and terminals

let tab = null
const drafts = new Map()
/// What stands there: the chats, the terminals of the Mac or the output of one script.
let side = "chats", script = null
const lastTab = {}
const tabs = () => side === "chats" ? (project?.chats ?? []).map(one => ({ ...one, isChat: !one.isPhone })) : side === "terminals" ? project?.terminals ?? [] : script?.tab ? [{ id: script.tab, title: script.name }] : []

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
  $("tabs").replaceChildren(...all.map(one => {
    const part = $("tab").content.cloneNode(true).firstElementChild, [open, close] = part.children
    part.classList.toggle("shown", one.id === tab)
    open.textContent = one.title
    if (side === "chats") open.prepend(icon(one.isPhone ? "terminal" : "chat"))
    open.setAttribute("aria-selected", one.id === tab)
    if (one.account) open.title = `${one.title}, ${one.account}`
    open.onclick = () => { select(one.id); showTabs() }
    close.onclick = () => closeTab(one)
    return part
  }))
  const one = shownTab()
  $("ended").hidden = !one?.problem
  $("ended").firstElementChild.textContent = one?.problem ?? ""
  $("account").hidden = side !== "chats" || !one || !project.hasAccounts
  $("account").textContent = one?.account ?? "Default"
  $("account").setAttribute("aria-label", `Claude account: ${$("account").textContent}`)
  seeKind()
  if ($("composer").hidden !== !one) { $("composer").hidden = !one; grow() }
  showMode()
}

let isChat = true, isRaw = false, isOurs = false
/// Those made here, which the Mac has not listed yet.
const ours = new Set()
function seeKind() {
  const one = shownTab()
  isOurs = one ? !!one.isPhone : ours.has(tab)
  isChat = side === "chats" && !isOurs
}

/// A chat of the Mac is messages; its terminal is only shown when asked for, and keeps its size.
function showMode() {
  const isTalk = isChat && !isRaw
  $("talk").hidden = !isTalk
  $("screen").hidden = $("keys").hidden = isTalk
  $("screen").classList.toggle("fixed-size", isChat)
  $("raw").hidden = !(isChat && isRaw)
  $("question").hidden = !isTalk || !asked
  $("stop").hidden = !isTalk || !isBusy
  $("slash").hidden = !isOurs
  $("text").autocapitalize = isChat ? "sentences" : "none"
  $("text").setAttribute("autocorrect", isChat ? "on" : "off")
  $("text").placeholder = isOurs ? "Type to Claude Code" : !isChat ? "Type a command" : !isTalk || !asked ? "Message Claude" : asked.isFree ? "Answer in your own words" : "Answer the question first"
}

function select(id) {
  if (id === tab) return
  if (tab && !isOurs) drafts.set(tab, $("text").value)
  tab = id
  typed = ""
  $("text").value = drafts.get(id) ?? ""
  grow()
  seeKind()
  isRaw = false
  clearTalk()
  $("rows").replaceChildren()
  $("cursor").hidden = true
  if (id) attach(id); else ask("detach").catch(() => {})
}

/// Claude Code starts when it is first seen, for the size it has then.
let isUnseen = false
function attach(id) {
  showMode()
  isUnseen = isOurs && !$("screen").clientWidth
  if (isUnseen) return void ask("detach").catch(() => {})
  const { cols, rows } = measure()
  screen.cols = cols
  screen.height = rows
  attempt(ask("attach", { tab: id, cols, rows, terminal: isRaw }))
}

$("add").onclick = () => {
  const add = (action, values) => () => attempt(ask(action, values).then(id => {
    if (action === "newPhoneChat") ours.add(id)
    select(id)
    $("text").focus()
  }))
  if (side === "terminals") return add("newTerminal")()
  const choices = [["New Claude Code", add("newPhoneChat"), "Its terminal, only here. Its /resume goes on with a conversation of the Mac."],
    ["New Chat on the Mac", add("newChat"), "Messages here, a tab there"], ["Continue Last Conversation on the Mac", add("newChat", { continues: true })]]
  if (tab && isChat) choices.push(isRaw ? ["Show This Chat as Messages", () => showRaw(false)] : ["Show Claude Code’s Terminal", () => showRaw(true)])
  choose(choices)
}

$("account").onclick = async () => {
  const chat = tab, menu = $("menu")
  const show = all => choose([["Claude account"], ...all.map(one => [one.isCurrent ? `✓ ${one.name}` : one.name, () => changeAccount(chat, one), one.login || "Asking who is logged in…"])])
  try {
    show(await ask("accounts", { tab: chat }))
    const isOpen = menu.querySelector("ul").firstChild
    const all = await ask("accounts", { tab: chat, asks: true })
    // Another menu may be there by now.
    if (menu.open && menu.querySelector("ul").firstChild === isOpen) { menu.close(); show(all.map(one => ({ ...one, login: one.login || "Not known" }))) }
  } catch (error) { note(error.message) }
}

/// Asks what becomes of the conversation, as the Mac does.
async function changeAccount(chat, one) {
  if (one.isCurrent) return
  $("note").classList.remove("on")
  const isPhone = !!project?.chats.find(other => other.id === chat)?.isPhone
  const use = handsOver => () => attempt(ask("useAccount", { tab: chat, account: one.id, handsOver }).then(id => {
    if (isPhone) ours.add(id)
    if (side === "chats") select(id)
  }))
  try {
    const { title, text, handOver } = await ask("accountChange", { tab: chat, account: one.id })
    if (!handOver) { if (await question(title, text, "Switch")) use(false)(); return }
    choose([[title], ["Continue This Conversation", use(true), handOver], ["New Chat", use(false), `This one stays open with its account. ${text}`], ["Cancel", () => {}]])
  } catch (error) { note(error.message) }
}

async function closeTab(one) {
  if (one.isPhone && !await question(`Close “${one.title}”?`, "This ends Claude Code in this tab. The conversation is kept: /resume finds it.", "Close")) return
  if (one.isChat && !await question(`Close “${one.title}”?`, "This ends Claude Code in this tab, on the Mac too. The conversation is kept.", "Close")) return
  try {
    if (await ask("close", { tab: one.id }) === "busy" && await question(`Close “${one.title}”?`, "A command is still running in it. Closing the terminal stops it.", "Close")) await ask("close", { tab: one.id, isSure: true })
  } catch (error) { note(error.message) }
}
$("again").onclick = () => attempt(ask("again", { tab }))

// A chat as messages

let items = [], asked = null, isBusy = false, sent = [], isTalkAtEnd = true
$("talk").onscroll = () => { const box = $("talk"); isTalkAtEnd = box.scrollHeight - box.scrollTop - box.clientHeight < 60 }
const toLatest = () => { $("talk").scrollTop = $("talk").scrollHeight }
new ResizeObserver(() => { if (isTalkAtEnd) toLatest() }).observe($("talk"))

function clearTalk() {
  items = []
  sent = []
  asked = null
  isBusy = false
  isTalkAtEnd = true
  $("messages").replaceChildren()
  $("pending").replaceChildren()
  $("hint").hidden = true
  $("working").hidden = true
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
    sent = sent.filter(one => !said.includes(plain(one.text)))
  }
  isBusy = next.isWorking
  if (wasBusy && !isBusy) sent = []
  const isNewQuestion = next.question && next.question.number !== asked?.number
  asked = next.question ?? null
  showSent()
  $("working").hidden = !isBusy
  $("hint").hidden = items.length > 0 || sent.length > 0 || isBusy || !!asked
  $("hint").textContent = next.isStarting ? "Starting Claude Code" : "Nothing said yet"
  if (isNewQuestion) showQuestion()
  showMode()
  if (isTalkAtEnd || isNewQuestion) toLatest()
}

function showSent() {
  $("pending").replaceChildren(...sent.map(one => message({ kind: "you", text: one.text })))
}

function showQuestion() {
  const card = $("question")
  card.querySelector("pre").textContent = asked.text
  $("answers").replaceChildren(...asked.answers.map(answer => {
    const button = make("button", "", answer.title)
    if (answer.detail) button.append(make("span", "", answer.detail))
    button.onclick = () => reply(answer.number)
    return button
  }))
  card.querySelector("pre").scrollTop = 0
}
const reply = answer => attempt(ask("answer", { question: asked.number, answer }))
$("refuse").onclick = () => reply(null)
$("stop").onclick = () => tell({ do: "key", text: "\x1b" })

function message(item) {
  const row = make("div", item.kind)
  if (item.kind === "you") {
    row.append(make("p", "", item.text || " "))
    if (item.images) row.firstChild.append(make("small", "", item.images === 1 ? "1 picture" : `${item.images} pictures`))
  } else if (item.kind === "note") {
    row.classList.toggle("bad", !!item.isProblem)
    row.textContent = item.text
  } else if (item.kind === "claude") row.append(...item.blocks.map(block))
  else if (item.kind === "tools") {
    const details = make("details"), summary = make("summary", "", item.text), list = make("ul")
    if (item.calls.some(call => call.state === "failed")) summary.classList.add("bad")
    list.append(...item.calls.map(call => {
      const line = make("li", call.state)
      if (!call.path) { line.textContent = call.title; return line }
      const button = make("button", "", call.title)
      button.onclick = () => showChange(call.path)
      line.append(button)
      return line
    }))
    details.append(summary, list)
    row.append(details)
  }
  return row
}

function showChange(file) {
  if (![...project.files, ...project.others].some(([one]) => one === file)) return openFile(file)
  if (isWide.matches) { area = lastArea = "changes"; stacks.changes = [{ view: "changes" }] }
  openChange(file, isWide.matches ? "changes" : "chat")
}

const styles = [[1, "em"], [2, "strong"], [4, "s"], [8, "code"]]
function inline(pieces) {
  return pieces.map(one => {
    if (typeof one === "string") return one
    const [text, style, address] = one
    if (address) {
      if (!/^(https?|mailto):/i.test(address)) return text
      const link = make("a", "", text)
      link.href = address
      link.target = "_blank"
      link.rel = "noopener noreferrer"
      return link
    }
    return styles.filter(([bit]) => style & bit).reverse().reduce((inner, [, tag]) => { const outer = make(tag); outer.append(inner); return outer }, text)
  })
}

function block(one) {
  let element
  if (one.is === "code") { element = make("pre"); element.append(make("code", "", one.text.replace(/\n$/, ""))) }
  else if (one.is === "rule") element = make("hr")
  else if (one.is === "table") {
    element = make("div", "table")
    const table = make("table"), line = (cells, tag) => { const row = make("tr"); row.append(...cells.map(cell => { const box = make(tag); box.append(...inline(cell)); return box })); return row }
    table.append(line(one.header, "th"), ...one.rows.map(cells => line(cells, "td")))
    element.append(table)
  } else {
    element = make(one.is === "h" ? "h3" : "p", one.is === "li" ? `item in${Math.min(4, one.depth)}` : "")
    if (one.is === "li") element.append(make("span", "", one.marker))
    const text = make("span")
    text.append(...inline(one.text))
    element.append(text)
  }
  if (one.quote) element.classList.add("quote")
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
  tallest = Math.max(tallest, visualViewport.height)
  document.body.style.height = isTouch.matches ? `${visualViewport.height}px` : ""
  // The keyboard leaves no room for the tabs.
  document.body.classList.toggle("typing", isTouch.matches && visualViewport.height < tallest - 140)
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
  // A new Claude Code ends in empty rows, which a keyboard would leave as the only ones to see.
  let isEmpty = isChat || isOurs
  for (const line of [...box.children].reverse()) line.hidden = isEmpty = isEmpty && !line.textContent.trim()
  const cursor = $("cursor"), line = screen.lines.get(next.cursor[0]), one = shownTab()
  // Claude Code draws its own.
  cursor.hidden = !line || !one || isChat || isOurs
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
  letGo()
}

// In Claude Code of the phone each letter goes there at once, so that its lists of commands and files follow.

/// What of the field is there already.
let typed = ""
const letters = text => [...new Intl.Segmenter(undefined, { granularity: "grapheme" }).segment(text)].map(one => one.segment)

/// A keyboard also changes what was typed before: accents, corrections, a word it proposed.
function passOn() {
  const old = letters(typed), now = letters($("text").value)
  let same = 0
  while (same < old.length && same < now.length && old[same] === now[same]) same++
  typed = $("text").value
  isAtEnd = true
  for (let left = old.length - same; left > 0; left--) tell({ do: "key", text: "\x7f" })
  const added = now.slice(same).join("")
  if (added) tell({ do: "key", text: added, isPaste: added.includes("\n") })
}

/// After another key the input there can be something else: the field begins anew.
function letGo() {
  if (!isOurs) return
  $("text").value = typed = ""
  grow()
}

function sendOurs() {
  passOn()
  tell({ do: "key", text: "\r" })
  letGo()
}
$("slash").onclick = () => {
  $("text").value += "/"
  passOn()
  $("text").focus()
}

function grow() {
  const field = $("text")
  // Hidden it has no height to go by.
  if (!field.offsetParent) return
  field.style.height = "auto"
  field.style.height = `${Math.min(140, field.scrollHeight + 2)}px`
}
$("text").oninput = () => { grow(); if (isOurs) passOn() }
new ResizeObserver(grow).observe($("composer"))
$("text").addEventListener("beforeinput", event => {
  // Some keyboards say nothing else of their Return key.
  if (isOurs && !hasShift && ["insertLineBreak", "insertParagraph"].includes(event.inputType)) {
    event.preventDefault()
    return sendOurs()
  }
  if (!hasCtrl || !event.data) return
  const code = control(event.data)
  event.preventDefault()
  setCtrl(false)
  if (code) tell({ do: "key", text: code })
  letGo()
})
let hasShift = false
$("text").onkeydown = event => {
  hasShift = event.shiftKey
  if (isOurs && !event.isComposing && !event.metaKey && event.key.length > 1 && !(event.key === "Enter" && event.shiftKey) && !(["Backspace", "Delete"].includes(event.key) && event.target.value)
    || isOurs && event.ctrlKey && !event.altKey) {
    const message = keyOf(event)
    if (!message) return
    event.preventDefault()
    isAtEnd = true
    tell({ do: "key", ...message })
    return letGo()
  }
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
  if (isOurs) return sendOurs()
  if (!text.trim()) return
  isSending = true
  isAtEnd = isTalkAtEnd = true
  try {
    if (await ask("send", { text })) {
      if (tab === to && field.value === text) field.value = ""
      drafts.delete(to)
      grow()
      if (isChat && !isRaw && tab === to) {
        const one = { text }
        if (!items.slice(-3).some(item => item.kind === "you" && plain(item.text) === plain(text))) sent.push(one)
        showSent()
        toLatest()
        // The menus of commands are only in the terminal.
        if (/^\/(?!clear\b)[a-z][\w:-]*(\s|$)/i.test(text)) setTimeout(() => { if (tab === to && !isRaw && !isBusy && !asked && sent.includes(one)) showRaw(true) }, 1500)
        // Some commands leave nothing in the conversation.
        setTimeout(() => { if (!isBusy && sent.includes(one)) { sent = sent.filter(other => other !== one); showSent() } }, 8000)
      }
    } else note(isRaw ? "Claude Code did not take the text. Is it asking something? Answer with the keys first." : "Claude Code did not take the text. Answer its question first, or look at its terminal with +.")
  } catch (error) { note(error.message) }
  isSending = false
}

const keys = { ArrowUp: "up", ArrowDown: "down", ArrowLeft: "left", ArrowRight: "right", Home: "home", End: "end" }
const texts = { Enter: "\r", Backspace: "\x7f", Tab: "\t", Escape: "\x1b", Delete: "\x1b[3~" }
function keyOf(event) {
  let message = null
  if (event.ctrlKey && !event.altKey && event.key.length === 1) { const code = control(event.key); if (code) message = { text: code } }
  else if (keys[event.key] && !event.shiftKey) message = { key: keys[event.key] }
  else if (event.key === "Tab" && event.shiftKey) message = { text: "\x1b[Z" }
  else if (event.key === "Enter" && event.shiftKey) message = { text: "\x1b\r" }
  else if (texts[event.key]) message = { text: texts[event.key] }
  else if (event.key.length === 1 && !event.ctrlKey) message = { text: event.key }
  return message
}
$("screen").onkeydown = event => {
  if (event.metaKey || event.isComposing || !tab) return
  const message = keyOf(event)
  if (!message) return
  event.preventDefault()
  isAtEnd = true
  tell({ do: "key", ...message })
  letGo()
}
// A tap brings up the keyboard, as in a terminal.
$("screen").onclick = () => { if (isOurs && isTouch.matches && getSelection().isCollapsed) $("text").focus() }
$("screen").addEventListener("paste", event => {
  const text = event.clipboardData.getData("text")
  if (!text) return
  event.preventDefault()
  tell({ do: "key", text, isPaste: true })
})
