"use strict"

// A Mac that is only played. The page of a phone asks here what it asks the real one and gets invented answers: nothing leaves the browser.
;(() => {
  const now = () => Date.now() / 1000, hours = count => now() - count * 3600, days = count => hours(count * 24)
  const copy = value => JSON.parse(JSON.stringify(value))

  // What the page talks and remembers with is replaced, so that it meets no server and keeps nothing.

  const memory = () => {
    const all = new Map()
    return { getItem: key => all.get(key) ?? null, setItem: (key, value) => void all.set(key, String(value)), removeItem: key => void all.delete(key), clear: () => all.clear() }
  }
  const replace = (owner, name, value) => { try { Object.defineProperty(owner, name, { configurable: true, value }) } catch {} }
  for (const name of ["localStorage", "sessionStorage"]) replace(window, name, memory())
  replace(window, "indexedDB", { open() {
    const opening = { result: { close() {}, transaction() {
      const action = { objectStore: () => ({ get: () => ({ result: { id: "played", number: "000000" } }), put: () => ({}), delete: () => ({}) }) }
      setTimeout(() => action.oncomplete?.())
      return action
    } } }
    setTimeout(() => opening.onsuccess?.())
    return opening
  } })
  window.history.replaceState = () => {}
  // Nothing may ask the visitor of a website for notifications.
  for (const name of ["PushManager", "Notification"]) try { delete window[name] } catch {}
  if (window.Notification) Notification.requestPermission = async () => "denied"
  // The page hears of a chat to show as from a notification: that is how it is led into the project.
  let lead = null
  replace(navigator, "serviceWorker", { addEventListener: (name, work) => { if (name === "message") lead = work }, register: async () => {}, ready: new Promise(() => {}) })
  let socket = null, paired = 0
  /// A phone that was unpaired is taken again with any code, after a moment in which a real Mac would be asked.
  window.fetch = async (address, options) => {
    const path = String(address)
    if (path.endsWith("/api/unpair")) { const old = socket; socket = null; old?.onclose?.() }
    if (path.endsWith("/api/pair") && options?.method === "POST") { paired = Date.now(); return new Response(JSON.stringify({ id: "played", number: "27 14" }), { status: 200 }) }
    if (path.endsWith("/api/pair/state")) return new Response(null, { status: Date.now() - paired > 2400 ? 204 : 200 })
    return new Response("", { status: 200 })
  }
  const say = message => setTimeout(() => socket?.onmessage?.({ data: JSON.stringify(message) }), 40)
  const tell = (event, more) => say({ event, ...more })
  window.WebSocket = class {
    constructor() {
      this.readyState = 0
      socket = this
      setTimeout(() => { this.readyState = 1; this.onopen?.(); if (!paired) lead?.({ data: { path: "/coffee-shop", chat: chats[0]?.id } }) }, 30)
    }
    send(text) {
      const message = JSON.parse(text)
      if (!message.id) return void hears(message)
      try { say({ id: message.id, ok: does[message.do] ? does[message.do](message) ?? null : notHere() }) } catch (problem) { say({ id: message.id, error: problem.message }) }
    }
    close() { this.readyState = 3 }
  }
  const refuse = text => { throw new Error(text) }
  const notHere = () => refuse("This page only plays the Mac. With yours, VibeDiff does this there.")

  // The files of the project as they are, and as they were before Claude changed them

  const text = (...lines) => lines.join("\n") + "\n"
  const cartBefore = text(
    'import { Coupon, discountFor } from "./coupon";', '', 'export type Line = { name: string; price: number; quantity: number };', '',
    'export function subtotal(lines: Line[]): number {', '  let sum = 0;', '  for (const line of lines) sum += line.price * line.quantity;', '  return sum;', '}', '',
    'export function total(lines: Line[], coupon?: Coupon): number {', '  const amount = subtotal(lines);', '  const paid = lines.every((line) => line.price > 0);', '  if (coupon && paid) {',
    '    return amount - discountFor(coupon, amount);', '  }', '  return amount;', '}', '',
    'export function count(lines: Line[]): number {', '  return lines.reduce((sum, line) => sum + line.quantity, 0);', '}')
  const receiptBefore = text(
    'import { Line, subtotal, total } from "./cart";', 'import { Coupon } from "./coupon";', '', '/** What the printer at the counter gets. */',
    'export function receipt(lines: Line[], coupon?: Coupon): string {', '  const rows = lines.map((line) => `${line.quantity} x ${line.name}`);', '  rows.push(`Subtotal ${subtotal(lines).toFixed(2)}`);',
    '  rows.push(`Total ${total(lines, coupon).toFixed(2)}`);', '  return rows.join("\\n");', '}')
  const menu = text(
    'export type Drink = { name: string; price: number; sizes: string[] };', '', 'export const menu: Drink[] = [', '  { name: "Espresso", price: 2.2, sizes: ["single", "double"] },',
    '  { name: "Flat white", price: 4, sizes: ["small", "large"] },', '  { name: "Cold brew", price: 4.5, sizes: ["small", "large"] },', '];', '',
    'export function drink(name: string): Drink | undefined {', '  return menu.find((item) => item.name === name);', '}')
  const readme = text('# Coffee shop', '', 'A small ordering app.', '', '`npm run dev` starts it.')
  const files = {
    ".gitignore": text("node_modules"),
    "README.md": readme,
    "package.json": text('{', '  "name": "coffee-shop",', '  "version": "1.4.0",', '  "scripts": {', '    "dev": "vite",', '    "test": "vitest run",', '    "build": "vite build"', '  }', '}'),
    "scripts/deploy.sh": text('#!/usr/bin/env bash', 'set -euo pipefail', 'npm run build'),
    "src/cart.ts": text(
      'import { Coupon, discountFor } from "./coupon";', '', 'export type Line = { name: string; price: number; quantity: number };', '',
      'export function subtotal(lines: Line[]): number {', '  return lines.reduce((sum, line) => sum + line.price * line.quantity, 0);', '}', '',
      'export function total(lines: Line[], coupon?: Coupon): number {', '  const amount = subtotal(lines);', '  if (!coupon) {', '    return amount;', '  }',
      '  const discount = discountFor(coupon, amount);', '  return Math.max(0, amount - discount);', '}', '',
      'export function count(lines: Line[]): number {', '  return lines.reduce((sum, line) => sum + line.quantity, 0);', '}'),
    "src/checkout.ts": text(
      'import { Line, total } from "./cart";', 'import { findCoupon } from "./coupon";', 'import { receipt } from "./receipt";', '',
      'export async function checkout(lines: Line[], code: string) {', '  const coupon = findCoupon(code);', '  // The discount is shown before the customer pays.', '  const amount = total(lines, coupon);',
      '  await pay(amount);', '  return receipt(lines, coupon);', '}', '', 'async function pay(amount: number) {', '  await fetch("/api/pay", { method: "POST", body: String(amount) });', '}'),
    "src/components/CartView.tsx": text(
      'import { Line, count, total } from "../cart";', '', 'export function CartView({ lines }: { lines: Line[] }) {', '  return (', '    <aside className="cart">',
      '      <h2>{count(lines)} items</h2>', '      <strong>{total(lines).toFixed(2)}</strong>', '    </aside>', '  );', '}'),
    "src/coupon.ts": text(
      'export type Coupon = { code: string; percent: number };', '', 'const coupons: Coupon[] = [', '  { code: "WELCOME", percent: 10 },', '  { code: "STUDENT", percent: 15 },', '];', '',
      'export function findCoupon(code: string): Coupon | undefined {', '  return coupons.find((coupon) => coupon.code === code);', '}', '',
      'export function discountFor(coupon: Coupon, amount: number): number {', '  return Math.round(amount * coupon.percent) / 100;', '}'),
    "src/menu.ts": menu,
    "src/receipt.ts": receiptBefore.replace("  rows.push(`Total", "  if (coupon) {\n    const discount = subtotal(lines) - total(lines, coupon);\n    rows.push(`${coupon.code} -${discount.toFixed(2)}`);\n  }\n  rows.push(`Total"),
    "test/cart.test.ts": text(
      'import { total } from "../src/cart";', '', 'test("a free item keeps the coupon", () => {', '  const lines = [', '    { name: "Flat white", price: 4, quantity: 2 },',
      '    { name: "Cookie", price: 0, quantity: 1 },', '  ];', '  expect(total(lines, { code: "WELCOME", percent: 10 })).toBe(7.2);', '});'),
  }
  /// What git has of a changed file: null for one that is new.
  const committed = { "src/cart.ts": cartBefore, "src/receipt.ts": receiptBefore, "test/cart.test.ts": null }, original = { ...committed }
  const hoursFile = text('export const hours = { weekday: "7:30 to 18:00", weekend: "9:00 to 17:00" };')

  // Code in the colors of the page: a word and the number of its color

  const keywords = new Set("import from export type function const let for of return if async await new test expect".split(" ")), kinds = new Set("string number boolean undefined void".split(" "))
  function paint(line, path) {
    const runs = [], put = (piece, look) => { if (!piece) return; if (look) runs.push([piece, look]); else if (typeof runs.at(-1) === "string") runs[runs.length - 1] += piece; else runs.push(piece) }
    const words = /\.(ts|tsx)$/.test(path) ? /(\/\/.*|\/\*.*?\*\/)|("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)|\b(\d+(?:\.\d+)?)\b|([A-Za-z_$][\w$]*)/g
      : path.endsWith(".json") ? /()("(?:[^"\\]|\\.)*")|\b(\d+(?:\.\d+)?)\b|()/g : path.endsWith(".sh") ? /(#.*)|("(?:[^"\\]|\\.)*")|()|^([a-z]+)/g : null
    if (!words) return [line]
    let end = 0
    for (const found of line.matchAll(words)) {
      const [whole, comment, string, number, name] = found, at = found.index, after = line.slice(at + whole.length)
      if (!whole) continue
      put(line.slice(end, at))
      end = at + whole.length
      if (comment) put(whole, 4)
      else if (string) put(whole, path.endsWith(".json") && /^\s*:/.test(after) ? 7 : 2)
      else if (number) put(whole, 9)
      else if (path.endsWith(".sh")) put(whole, 5)
      else if (keywords.has(name) && line[at - 1] !== ".") put(whole, after[0] === "(" ? 5 : 1)
      else if (/^<\/?$/.test(line.slice(Math.max(0, at - 2), at).replace(/^[^<]/, ""))) put(whole, 3)
      else if (kinds.has(name) || /^[A-Z]/.test(name)) put(whole, 6)
      else if (after[0] === "(") put(whole, 5)
      else if (line[at - 1] === "." || after[0] === "=" && after[1] === '"' || /^\??:/.test(after) && /\{[^()}]*$/.test(line.slice(0, at))) put(whole, 7)
      else put(whole)
    }
    put(line.slice(end))
    return runs.length ? runs : [""]
  }
  const linesOf = whole => whole.replace(/\n$/, "").split("\n")
  const rowsOf = (whole, path) => linesOf(whole).map((line, index) => ["", index + 1, paint(line, path)])

  /// The rows of a change as git would tell them: removed lines before added ones, and far from both only how many lines there are.
  function change(old, next, path, whole) {
    const a = old ? linesOf(old) : [], b = next ? linesOf(next) : [], same = Array.from({ length: a.length + 1 }, () => new Array(b.length + 1).fill(0))
    for (let i = a.length - 1; i >= 0; i--) for (let j = b.length - 1; j >= 0; j--) same[i][j] = a[i] === b[j] ? same[i + 1][j + 1] + 1 : Math.max(same[i + 1][j], same[i][j + 1])
    const rows = []
    let i = 0, j = 0, added = 0, removed = 0
    while (i < a.length || j < b.length) {
      if (i < a.length && j < b.length && a[i] === b[j]) { rows.push(["", j + 1, paint(b[j], path)]); i++; j++ }
      else if (i < a.length && (j === b.length || same[i + 1][j] >= same[i][j + 1])) { rows.push(["r", i + 1, paint(a[i], path)]); i++; removed++ }
      else { rows.push(["a", j + 1, paint(b[j], path)]); j++; added++ }
    }
    if (whole) return { added, removed, rows }
    const near = rows.map((_, at) => rows.slice(Math.max(0, at - 3), at + 4).some(([kind]) => kind)), short = []
    for (let at = 0; at < rows.length; at++) {
      if (near[at]) { short.push(rows[at]); continue }
      let until = at
      while (until < rows.length && !near[until]) until++
      if (until - at < 2) short.push(rows[at]); else { short.push(["f", until - at]); at = until - 1 }
    }
    return { added, removed, rows: short }
  }
  const sizeOf = (old, next) => { const { added, removed } = change(old, next, "", true); return [added, removed] }

  // The repository: its commits, of which each knows the files it changed, and what is not committed yet

  let number = 0
  const hash = () => (++number * 2654435761 % 4294967296).toString(16).padStart(8, "0").repeat(5)
  const commit = (subject, author, date, parents, changed) => ({ id: hash(), subject, author, date, parents, changed })
  const first = commit("Add the menu", "Mai", days(21), [], { "package.json": [null, files["package.json"]], "README.md": [null, text("# Coffee shop", "", "A small ordering app.")], "src/menu.ts": [null, menu.replace('  { name: "Cold brew", price: 4.5, sizes: ["small", "large"] },\n', "")], ".gitignore": [null, files[".gitignore"]] })
  const cart = commit("Add the cart", "Mai", days(20), [first.id], { "src/cart.ts": [null, cartBefore] })
  const coupons = commit("Coupons for new customers and students", "Linh", days(19), [cart.id], { "src/coupon.ts": [null, files["src/coupon.ts"]] })
  const view = commit("Show the cart beside the menu", "An", days(19) + 9000, [cart.id], { "src/components/CartView.tsx": [null, files["src/components/CartView.tsx"]] })
  const discount = commit("Take the discount off at the checkout", "Linh", days(18), [coupons.id], { "src/checkout.ts": [null, files["src/checkout.ts"]], "src/receipt.ts": [null, receiptBefore] })
  const merged = commit("Merge branch 'feature/coupons'", "Mai", days(15), [view.id, discount.id], {})
  const brew = commit("Add cold brew", "An", days(15) + 14000, [merged.id], { "src/menu.ts": [first.changed["src/menu.ts"][1], menu] })
  const deploy = commit("Deploy with one script", "Binh", days(14), [merged.id], { "scripts/deploy.sh": [null, files["scripts/deploy.sh"]] })
  const merged2 = commit("Merge branch 'feature/cold-brew'", "Mai", days(13), [deploy.id, brew.id], {})
  const opening = commit("Opening hours on the front page", "Linh", days(12), [merged2.id], { "src/hours.ts": [null, hoursFile] })
  const explain = commit("Explain how to start the shop", "Binh", days(11), [merged2.id], { "README.md": [first.changed["README.md"][1], readme] })
  const commits = [explain, opening, merged2, deploy, brew, merged, discount, view, coupons, cart, first]
  const repo = {
    branch: "fix/free-item", ahead: {},
    branches: { "fix/free-item": explain.id, main: explain.id, "feature/opening-hours": opening.id, "feature/cold-brew": brew.id, "feature/coupons": discount.id },
    remotes: { "origin/main": explain.id, "origin/feature/opening-hours": opening.id, "origin/feature/coupons": discount.id },
  }
  const short = id => id.slice(0, 7), commitOf = id => commits.find(one => one.id === id), ahead = () => repo.ahead[repo.branch] ??= []
  const changedFiles = () => Object.keys(committed).filter(path => committed[path] !== files[path]).sort()
  const markOf = (old, next) => old === null ? "?" : next === null ? "D" : "M"

  /// Newest first, with the lines beside each: its own, those that pass, and those that come from above and go on below.
  function log(all) {
    const tips = all ? [...Object.values(repo.branches), ...Object.values(repo.remotes)] : [repo.branches[repo.branch]], wanted = new Set()
    const reach = id => { if (!id || wanted.has(id)) return; wanted.add(id); commitOf(id).parents.forEach(reach) }
    tips.forEach(reach)
    const lanes = [], names = id => [...Object.entries(repo.branches).filter(([, at]) => at === id).map(([name]) => [name, "branch"]), ...Object.entries(repo.remotes).filter(([, at]) => at === id).map(([name]) => [name, "remote"])]
    return commits.filter(one => wanted.has(one.id)).map(one => {
      const above = lanes.flatMap((id, lane) => id === one.id ? [lane] : [])
      let own = above[0] ?? lanes.findIndex(id => !id)
      if (own < 0) own = lanes.length
      const passing = lanes.flatMap((id, lane) => id && id !== one.id ? [lane] : [])
      for (const lane of above) lanes[lane] = null
      const below = one.parents.map((parent, index) => {
        let lane = lanes.indexOf(parent)
        if (lane < 0) { lane = index === 0 ? own : lanes.findIndex((id, at) => !id && at !== own); if (lane < 0) lane = Math.max(lanes.length, own + 1); lanes[lane] = parent }
        return lane
      })
      return { id: one.id, short: short(one.id), subject: one.subject, author: one.author, date: one.date, names: names(one.id), lanes: [own, passing, above, below] }
    })
  }

  // The chats

  const paragraph = (...pieces) => ({ is: "p", text: pieces }), code = word => [word, 8]
  const read = (path, note) => ({ state: "done", verb: "Read", what: path, path, note, title: `Read ${path}` })
  const edit = (verb, path) => { const [added, removed] = sizeOf(committed[path], files[path]); return { state: "done", verb, what: path, path, added, removed, title: `${verb} ${path}` } }
  const run = state => ({ state, verb: state === "open" ? "Run" : "Ran", what: "npm test", title: "Run npm test" })
  const asking = () => ({
    number: ++number, text: "Bash command\n\n  npm test\n  Run the tests\n\nDo you want to proceed?", command: ["npm test", "Run the tests"],
    answers: [{ number: 1, title: "Yes" }, { number: 2, title: "Yes, and don’t ask again for npm test commands in", detail: "coffee-shop" }, { number: 3, title: "No, and tell Claude what to do differently" }],
  })
  const usage = {
    main: [{ kind: "session", group: "session", name: "5 hours", scope: null, percent: 42, resetsAt: now() + 9000, severity: "normal" }, { kind: "weekly_all", group: "weekly", name: "7 days", scope: null, percent: 18, resetsAt: now() + 250000, severity: "normal" },
      { kind: "weekly_scoped", group: "weekly", name: "7 days, Opus", scope: "Opus", percent: 61, resetsAt: now() + 250000, severity: "warning" }],
    studio: [{ kind: "session", group: "session", name: "5 hours", scope: null, percent: 93, resetsAt: now() + 2500, severity: "critical" }, { kind: "weekly_all", group: "weekly", name: "7 days", scope: null, percent: 55, resetsAt: now() + 360000, severity: "normal" }],
  }
  const accounts = [{ id: "main", name: "Main", login: "mai@example.com", tool: "claude" }, { id: "studio", name: "Studio", login: "mai@studio.example", tool: "claude" }]
  const earlier = [
    { id: "p1", title: "Add cold brew to the menu", branch: "feature/cold-brew", date: days(15), items: [{ kind: "you", text: "Add cold brew to the menu, in two sizes." }, { kind: "tools", calls: [{ state: "done", verb: "Edited", what: "src/menu.ts", path: "src/menu.ts", added: 1, removed: 0, title: "Edited src/menu.ts" }] },
      { kind: "claude", blocks: [paragraph("Cold brew is on the menu now, small and large, for 4.50.")] }] },
    { id: "p2", title: "Opening hours on the front page", branch: "feature/opening-hours", date: days(12), items: [{ kind: "you", text: "Show the opening hours on the front page." },
      { kind: "claude", blocks: [paragraph("The hours stand in ", code("src/hours.ts"), " now: weekdays from 7:30, weekends from 9:00.")] }] },
  ]
  const chats = [{
    id: "chat-1", title: "Fix the cart", account: "main", stage: "asks", since: now() - 40, question: asking(), choice: 0, timer: 0,
    items: [{ kind: "you", text: "The cart total ignores the coupon when an item is free. Fix it and run the tests." },
      { kind: "claude", blocks: [paragraph("The total only counts the coupon when every item has a price above zero, so one free cookie drops the whole discount.")] },
      { kind: "tools", calls: [read("src/cart.ts", "22 lines"), edit("Edited", "src/cart.ts"), edit("Edited", "src/receipt.ts"), edit("Wrote", "test/cart.test.ts"), run("open")] }],
  }]
  const sayNothingIsSent = { kind: "note", text: "Nothing is sent from this page. On your phone, this goes to Claude on your Mac." }
  const chatOf = id => chats.find(one => one.id === id) ?? refuse("This chat was closed.")
  const statusOf = chat => chat.stage === "asks" ? { is: "asks", text: "Asks whether to run npm test", since: chat.since } : chat.stage === "works" ? { is: "works", text: "Runs npm test", since: chat.since }
    : chat.stage === "done" ? { is: "done", text: "", since: chat.since } : { is: "quiet", text: "", since: null }
  const talkOf = chat => ({ from: 0, items: chat.items, isWorking: chat.stage === "works", question: chat.stage === "asks" ? chat.question : null, panel: null, past: chat.past ?? null, isStarting: false })

  // What the page is told

  let attached = null, looks = {}
  const scripts = [{ name: "dev", folder: "", isFile: false, command: "vite" }, { name: "test", folder: "", isFile: false, command: "vitest run" }, { name: "build", folder: "", isFile: false, command: "vite build" },
    { name: "deploy.sh", folder: "scripts", isFile: true, command: "" }]
  const project = () => ({
    name: "coffee-shop", branch: repo.branch, problem: null, news: 0, isBusy: false, isStopped: false, doing: null, isRunning: false, requests: "Pull Requests", waiting: pulls.filter(one => one.group === 0 && !one.merged).length, hasIssues: true, hasScripts: true,
    running: scripts.filter(one => one.state === "running").length, files: changedFiles().map(path => [path, markOf(committed[path], files[path]), ...sizeOf(committed[path], files[path])]),
    unpushed: ahead().map(one => ({ id: one.id, short: short(one.id), subject: one.subject, author: one.author, date: one.date })),
    chats: chats.map(one => ({ id: one.id, was: null, status: statusOf(one), title: one.title, account: accounts.find(account => account.id === one.account).name, tool: "claude", usage: usage[one.account], problem: null })), terminals: null,
  })
  const showProject = () => { tell("project", { value: project() }); noteStep() }
  const showChat = chat => { if (attached?.tab !== chat.id) return; if (attached.terminal) showScreen(chat.id, screenOf(chat)); else tell("chat", { tab: chat.id, value: talkOf(chat) }) }
  const showAll = chat => { showChat(chat); showProject() }

  function finish(chat, ran) {
    clearTimeout(chat.timer)
    const calls = chat.items.findLast(one => one.kind === "tools").calls
    calls.pop()
    if (ran) { calls.push(run("done")); chat.items.push({ kind: "claude", blocks: [paragraph("All 7 tests pass. The coupon now comes off the subtotal, and the total never goes below zero. The receipt shows the coupon too, and a new test covers a free item.")] }) }
    else chat.items.push({ kind: "note", text: "npm test was not run" })
    Object.assign(chat, { stage: "done", since: now() })
    showAll(chat)
  }

  function answer(chat, yes, atOnce = false) {
    if (chat.stage !== "asks") return
    if (!yes) return finish(chat, false)
    Object.assign(chat, { stage: "works", since: now() })
    showAll(chat)
    if (atOnce) finish(chat, true); else chat.timer = setTimeout(() => finish(chat, true), 1800)
  }

  // A terminal: rows of text, of which a part can have a color and a weight

  const dim = piece => [piece, null, null, 32, 0], bold = piece => [piece, null, null, 1, 0], colored = (piece, color) => [piece, color, null, 0, 0]
  let columns = 46
  function wrap(words, inset = 2, lead = "") {
    const rows = []
    let row = lead
    for (const word of words.split(" ")) { if (row.length + word.length + 1 > columns && row.trim()) { rows.push(row); row = " ".repeat(inset) + word } else row += (row === lead ? "" : " ") + word }
    return [...rows, row]
  }
  /// Claude Code as its terminal shows it, in words alone.
  function screenOf(chat) {
    const rows = [[bold("✻ " + chat.title)], [""]]
    for (const item of chat.items) {
      if (item.kind === "you") rows.push(...wrap(item.text, 2, "> ").map(row => [dim(row)]))
      else if (item.kind === "claude") rows.push(...wrap(item.blocks.map(block => block.text.map(piece => typeof piece === "string" ? piece : piece[0]).join("")).join(" "), 2, "⏺ ").map(row => [row]))
      else if (item.kind === "note") rows.push([dim("  " + item.text)])
      else for (const call of item.calls) rows.push([colored("⏺ ", call.state === "open" ? "#ecc04f" : "#5fbf8a"), bold(call.verb), `(${call.what})`])
      rows.push([""])
    }
    if (chat.stage === "asks") rows.push(["Do you want to proceed?"], ...chat.question.answers.map((one, at) => [at === chat.choice ? colored("❯ ", "#ff8abb") : "  ", `${one.number}. ${one.title}${one.detail ? " " + one.detail : ""}`.slice(0, columns - 3)]), [""], [dim("Esc to cancel")])
    else if (chat.stage === "works") rows.push([colored("✻ Running npm test…", "#ff8abb")])
    else rows.push([dim("─".repeat(columns - 1))], ["> "], [dim("─".repeat(columns - 1))], [dim("  ? for shortcuts")])
    return rows
  }
  const showScreen = (tab, rows) => tell("screen", { tab, value: { new: true, rows: rows.map((runs, at) => [at, runs]), top: 0, cursor: [rows.length - 1, 0] } })

  const outputs = {
    dev: [[""], [dim("> coffee-shop@1.4.0 dev")], [dim("> vite")], [""], [""], ["  ", [" VITE ", "#0f1012", "#6fcf97", 1, 0], colored(" v7.1.2", "#6fcf97"), dim("  ready in "), "214 ms"], [""],
      [colored("  ➜", "#6fcf97"), bold("  Local"), ":   ", colored("http://localhost:5173/", "#6fc3c9")], [dim("  ➜  Network: use --host to expose")], [""]],
    test: [[""], [dim("> coffee-shop@1.4.0 test")], [dim("> vitest run")], [""], [colored(" ✓ ", "#6fcf97"), "test/cart.test.ts ", dim("(7 tests) 12ms")], [""], [dim(" Test Files  "), colored("1 passed", "#6fcf97"), dim(" (1)")], [dim("      Tests  "), colored("7 passed", "#6fcf97"), dim(" (7)")], [""]],
    build: [[""], [dim("> coffee-shop@1.4.0 build")], [dim("> vite build")], [""], [colored("✓", "#6fcf97"), " 34 modules transformed."], [dim("dist/"), "index.html  ", dim("0.46 kB")], [dim("dist/assets/"), "index.js    ", dim("61.20 kB")], [colored("✓ built in 420ms", "#6fcf97")], [""]],
  }
  outputs["deploy.sh"] = outputs.build
  const scriptOf = message => scripts.find(one => one.name === message.name && one.folder === message.folder) ?? refuse("This script is not there any more.")
  const showScripts = () => {
    const row = one => ({ name: one.name, folder: one.folder, isFile: one.isFile, command: one.command, state: one.state ?? null, status: one.status ?? null, tab: one.state ? `run-${one.name}` : null })
    tell("look", { at: "scripts", value: [{ name: "coffee-shop", side: "npm", scripts: scripts.filter(one => !one.isFile).map(row) }, { name: "Shell Scripts", side: "", scripts: scripts.filter(one => one.isFile).map(row) }] })
  }
  function endScript(one, status) {
    clearTimeout(one.timer)
    Object.assign(one, { state: "ended", status })
    showScripts()
    showProject()
  }

  // Pull requests

  const prose = (...paragraphs) => paragraphs.map(one => Array.isArray(one) ? paragraph(...one) : typeof one === "string" ? paragraph(one) : one)
  const item = words => ({ is: "li", marker: "•", depth: 0, text: words })
  const pulls = [
    { number: 128, group: 0, title: "Keep the coupon when an item is free", author: "mai", date: days(9), status: "Waiting for you", head: "fix/free-item", base: "main", approved: false, blocker: "Rules of main are not met",
      body: [paragraph("One free cookie in the cart dropped the whole discount."), { is: "h", level: 2, text: ["Summary"] }, item([code("total"), " takes the coupon off the ", ["subtotal", 2], ", and never goes below zero."]), item(["The receipt shows the coupon."]), item(["A test for a cart with a free item."])],
      reviewers: [["an", "approved"], ["binh", "commented"], ["linh", "waiting"], ["dev-front-end", "waiting"]], checks: [["test", "passed"], ["lint", "passed"], ["deploy", "running"]], paths: ["src/cart.ts", "src/receipt.ts", "test/cart.test.ts"],
      activity: [{ author: "an", date: days(10), what: "", body: prose("Tried it at the counter, the receipt is right now."), lines: [] }, { author: "binh", date: days(9), what: "reviewed", body: prose("One question about the total, the rest looks good."), lines: [] },
        { thread: { id: "thread-1", path: "src/cart.ts", line: 15, isResolved: false, isOutdated: false, canResolve: true, code: [["", 13, "  }"], ["r", 17, "  return amount;"], ["a", 14, "  const discount = discountFor(coupon, amount);"], ["a", 15, "  return Math.max(0, amount - discount);"]],
          comments: [{ author: "binh", date: days(9), body: prose("Should the discount be rounded before it is taken off?") }, { author: "mai", date: days(9) + 1200, body: prose([code("discountFor"), " already rounds to cents, so the total stays exact."]) }] } },
        { author: "an", date: days(8), what: "approved", body: [], lines: [] }] },
    { number: 126, group: 0, title: "Sizes for cold brew", author: "an", date: days(9), status: "Checks running", head: "feature/cold-brew-sizes", base: "main", approved: false, body: prose("Cold brew comes in a third size, for the summer."), reviewers: [["linh", "waiting"]], checks: [["test", "running"], ["lint", "passed"]], paths: ["src/menu.ts"], activity: [] },
    { number: 121, group: 1, title: "Opening hours on the front page", author: "binh", date: days(9), status: "You commented", head: "feature/opening-hours", base: "main", approved: false, body: prose("The front page says when the shop is open."), reviewers: [["linh", "commented"]], checks: [["test", "passed"], ["lint", "passed"]], paths: ["src/hours.ts"],
      activity: [{ author: "linh", date: days(9), what: "reviewed", body: prose("Could the weekend hours stand on a line of their own?"), lines: [] }] },
    { number: 124, group: 2, title: "Print the receipt twice", author: "linh", date: days(9), status: "Approved", head: "feature/two-receipts", base: "main", approved: false, isOwn: true, body: prose("One receipt for the guest, one for the kitchen."), reviewers: [["mai", "approved"]], checks: [["test", "passed"], ["lint", "passed"]], paths: ["src/receipt.ts"], activity: [{ author: "mai", date: days(8), what: "approved", body: [], lines: [] }] },
  ]
  const pullID = one => ({ repository: "coffee/shop", number: one.number }), pullOf = id => pulls.find(one => one.number === id?.number) ?? refuse("This pull request is not there any more.")
  /// What a pull request changed. Only the one of this branch has its real files: the others get a line of their own.
  const pullChange = (one, path) => one.number === 128 ? [original[path], files[path]] : path === "src/hours.ts" ? [null, hoursFile] : [files[path], files[path].replace(/\n$/, `\n// ${one.title}\n`)]
  const showPulls = () => tell("look", { at: "pulls", value: { title: "Pull Requests", isLoading: false, problem: null, groups: ["Waiting for your review", "You’re reviewing", "Your pull requests"].map((title, group) => ({ title,
    pulls: pulls.filter(one => one.group === group && !one.merged).map(one => ({ id: pullID(one), title: one.title, label: `#${one.number}`, author: one.author, date: one.date, status: one.status })) })) } })
  const showPull = one => tell("look", { at: "pull", value: {
    id: pullID(one), title: one.title, label: `#${one.number}`, author: one.author, state: one.merged ? "Merged" : "Open", isApproved: one.approved, head: one.head, base: one.base, problem: null, body: one.body, reviewers: one.reviewers, checks: one.checks, activity: one.activity,
    files: one.paths.map(path => { const [old, next] = pullChange(one, path); return [path, markOf(old, next), ...sizeOf(old, next)] }), commit: "a".repeat(40), service: "GitHub", isOpen: !one.merged, isOwn: !!one.isOwn,
    merging: one.merged ? null : { methods: [["squash", "Squash and merge", "The commits become one on main."]], blocker: one.blocker ?? (one.checks.some(([, state]) => state === "running") ? "A check is still running" : null) } } })

  // Issues

  const states = [["todo", "Todo", "#e2e2e2", "unstarted"], ["doing", "In Progress", "#f2c94c", "started"], ["ready", "Ready", "#4cb782", "started"], ["later", "Backlog", "#bec2c8", "backlog"], ["done", "Done", "#5e6ad2", "completed"]].map(([id, name, color, kind]) => ({ id, name, color, kind }))
  const stateOf = id => states.find(one => one.id === id), priorities = ["", "Urgent", "High", "Medium", "Low"]
  const issue = (key, title, state, priority, age, project, depth = 0, parent = null) => ({ number: `SHOP-${key}`, title, state, priority, date: hours(age), project, depth, parent, comments: [] })
  const issues = [
    issue(12, "Round the total after the discount", "todo", 1, 0.2, "Coupons"), issue(32, "Test totals with three decimals", "todo", 3, 2, "Coupons", 1, "SHOP-12"), issue(33, "Cover coupons above 100%", "todo", 0, 2, "Coupons", 2, "SHOP-32"),
    issue(31, "Round each line of the bill", "doing", 2, 1, "Coupons", 1, "SHOP-12"), issue(21, "Let guests order without an account", "todo", 3, 50, "Checkout"), issue(27, "Remember the size of a drink", "todo", 4, 80, "Menu"),
    issue(17, "Load the menu before the pictures are there", "ready", 3, 26, "Menu"), issue(40, "Show the wait at the counter", "ready", 4, 90, "Kitchen"), issue(4, "Remember the last order", "later", 0, 400, null), issue(25, "Print the bill for a table", "later", 4, 700, "Kitchen"),
    issue(34, "Tell the kitchen about the new total", "done", 0, 60, "Coupons", 1, "SHOP-12"),
  ]
  issues[0].comments = [{ author: "an", date: hours(20), body: [{ blocks: prose("Does this also happen with two coupons?") }] }, { author: "mai", date: hours(19), isAnswer: true, body: [{ blocks: prose(["Yes, and then it is off by ", ["two", 2], " cents."]) }] }]
  const issueOf = key => issues.find(one => one.number === key) ?? refuse("This issue is not there any more.")
  const issueRow = one => ({ number: one.number, title: one.title, priority: one.priority, priorityName: priorities[one.priority], project: one.project, date: one.date, depth: one.depth, state: stateOf(one.state) })
  const showIssues = () => tell("look", { at: "issues", value: { isLoading: false, problem: null, groups: states.slice(0, 4).map(state => ({ state, issues: issues.filter(one => one.state === state.id).map(issueRow) })) } })
  const bill = "data:image/svg+xml;base64," + btoa('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 150"><rect width="240" height="150" fill="#f4f1ea"/><g font-family="Menlo, monospace" font-size="13" fill="#2b2b2b"><text x="20" y="34">Coffee shop</text><text x="20" y="66">1 x Beans</text><text x="220" y="66" text-anchor="end">8.90</text><text x="20" y="88">SPRING15</text><text x="220" y="88" text-anchor="end">-1.335</text><text x="20" y="120" font-weight="700">Total</text><text x="220" y="120" text-anchor="end" font-weight="700">7.565</text></g></svg>')
  const showIssue = one => tell("look", { at: "issue", value: {
    ...issueRow(one), states, problem: null, assignee: "linh", due: one.number === "SHOP-12" ? "31 Dec" : null, branch: `mai/${one.number.toLowerCase()}-${one.title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/-$/, "")}`,
    labels: one.number === "SHOP-12" ? [["Bug", "#eb5757"], ["Checkout", "#4ea7fc"]] : [], parent: one.parent ? issueRow(issueOf(one.parent)) : null, children: issues.filter(other => other.parent === one.number).map(issueRow),
    links: one.number === "SHOP-12" ? [["Prices in the cart", "https://example.com/prices"]] : [], comments: one.comments,
    body: one.number === "SHOP-12" ? [{ blocks: [paragraph("With a coupon of 15% the total can have three decimals, and the bill then differs from what the card is charged."), { is: "li", marker: "1.", depth: 0, text: ["Put a bag of beans for 8.90 in the cart"] },
      { is: "li", marker: "2.", depth: 0, text: ["Use the coupon ", code("SPRING15")] }, { is: "li", marker: "3.", depth: 0, text: ["Look at the total"] }, paragraph(["Expected:", 2], " 7.57"), { is: "code", language: "ts", text: paint("const total = price * (1 - discount)", "a.ts") }] }, { picture: "bill", title: "The bill" }] : [],
  } })
  const lookAgain = () => {
    if (looks.list === "pulls") showPulls()
    if (looks.list === "issues") showIssues()
    if (looks.list === "scripts") showScripts()
    if (looks.pull) showPull(pullOf(looks.pull))
    if (looks.issue) showIssue(issueOf(looks.issue))
  }

  // The drawings beside the names of files

  const sign = (letters, color) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect x="1.5" y="1.5" width="17" height="17" rx="4" fill="${color}"/><text x="10" y="13.5" text-anchor="middle" font-family="-apple-system, system-ui, sans-serif" font-size="8.5" font-weight="700" fill="#fff">${letters}</text></svg>`
  const folder = lid => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><path d="M2 6a2 2 0 0 1 2-2h3.6l1.8 2H16a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2z" fill="#ff8abb" fill-opacity="${lid}"/></svg>`
  const drawings = { 1: sign("", "#5c5e6a"), 2: sign("TS", "#2f7fd0"), 3: sign("TSX", "#1b9db3").replace('font-size="8.5"', 'font-size="6.5"'), 4: sign("{ }", "#b98a1b"), 5: sign("MD", "#5b62d6"), 6: sign("$", "#3f8f5b"), 10: folder(".9"), 11: folder(".55") }
  const drawingOf = path => /\.tsx$/.test(path) ? 3 : /\.ts$/.test(path) ? 2 : /\.json$/.test(path) ? 4 : /\.md$/.test(path) ? 5 : /\.sh$/.test(path) ? 6 : 1

  // What the page asks

  const paths = () => Object.keys(files).sort(), groupOf = {}
  const does = {
    projects: () => ({ open: [{ path: "/coffee-shop", name: "coffee-shop", branch: repo.branch, status: statusOf(chats[0] ?? {}), changes: changedFiles().length, group: groupOf["/coffee-shop"] ?? null }],
      recent: [["roastery-api", "~/Projects"], ["menu-board", "~/Projects"], ["loyalty-app", "~/Projects/studio"]].map(([name, place]) => ({ path: `/${name}`, name, place, group: groupOf[`/${name}`] ?? null })), groups: [...new Set(Object.values(groupOf))].sort() }),
    group: ({ path, group }) => { if (group) groupOf[path] = group; else delete groupOf[path]; return does.projects() },
    renameGroup: ({ group, to }) => { for (const path in groupOf) if (groupOf[path] === group) { if (to) groupOf[path] = to; else delete groupOf[path] } return does.projects() },
    open: () => refuse("Only the coffee shop is open on this Mac, which is played. On yours, any project that you had open before comes up."),
    usage: () => accounts.map(one => ({ name: one.name, login: one.login, usage: usage[one.id] })),
    watch: () => void showProject(),
    leave: () => { attached = null; looks = {} },
    look: message => { looks = { list: message.list, pull: message.pull, issue: message.issue }; lookAgain() },

    folders: ({ paths: asked }) => Object.fromEntries(asked.map(folder => {
      const inside = paths().filter(path => path.startsWith(folder ? folder + "/" : "")).map(path => path.slice(folder ? folder.length + 1 : 0)), names = [...new Set(inside.map(path => path.split("/")[0]))], changed = changedFiles()
      const rows = names.map(name => { const own = folder ? `${folder}/${name}` : name, isFolder = !(own in files); return [name, isFolder, isFolder ? (changed.some(path => path.startsWith(own + "/")) ? "M" : "") : changed.includes(own) ? markOf(committed[own], files[own]) : ""] })
      return [folder, rows.sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))]
    })),
    icons: ({ files: some, folders: others, known }) => ({ files: some.map(drawingOf), folders: others.map(() => 10), drawings: Object.fromEntries(Object.entries(drawings).filter(([number]) => !known.includes(Number(number))).map(([number, drawing]) => [number, btoa(drawing)])) }),
    find: ({ text: typed }) => { const word = typed.toLowerCase().replace(/:\d+$/, ""), all = [...new Set(paths().flatMap(path => path.split("/").slice(0, -1).map((_, at, parts) => parts.slice(0, at + 1).join("/") + "/")))]; return [...paths(), ...all].filter(path => path.toLowerCase().includes(word)).slice(0, 50) },
    search: ({ text: typed, matchesCase, wholeWords, isRegex, folder: inside }) => {
      let pattern
      try { pattern = new RegExp(isRegex ? typed : (wholeWords ? "\\b" : "") + typed.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + (wholeWords ? "\\b" : ""), matchesCase ? "g" : "gi") } catch { refuse("This is no regular expression") }
      const found = paths().filter(path => !inside || path.startsWith(inside + "/")).map(path => [path, linesOf(files[path]).flatMap((line, at) => {
        const runs = []
        let end = 0
        for (const match of line.matchAll(pattern)) { if (!match[0]) break; runs.push(line.slice(end, match.index), [match[0], 0, true]); end = match.index + match[0].length }
        return runs.length ? [[at + 1, [...runs, line.slice(end)]]] : []
      })]).filter(([, lines]) => lines.length)
      return { files: found, hasMore: false }
    },
    file: ({ path }) => path in files ? { rows: rowsOf(files[path], path), more: 0, ...(path === "README.md" ? { blocks: [{ is: "h", level: 1, text: ["Coffee shop"] }, paragraph("A small ordering app."), paragraph(code("npm run dev"), " starts it.")] } : {}) } : { message: "This file is not there any more." },
    diff: ({ path, whole }) => path in committed ? { more: 0, ...change(committed[path], files[path], path, whole) } : { message: "Nothing has changed in this file." },
    commitDiff: ({ commit: id, path, whole }) => { const [old, next] = commitOf(id).changed[path]; return { more: 0, ...change(old, next, path, whole) } },
    commitFiles: ({ commit: id }) => { const one = commitOf(id); return { text: one.subject, files: Object.entries(one.changed).map(([path, [old, next]]) => [path, markOf(old, next) === "?" ? "A" : markOf(old, next)]) } },
    log: ({ skip, all }) => ({ commits: skip ? [] : log(all), hasMore: false }),

    commit: ({ paths: chosen, message }) => {
      const subject = message.trim().split("\n")[0], changed = Object.fromEntries(chosen.map(path => [path, [committed[path], files[path]]]))
      if (!subject || !chosen.length) refuse("A commit needs a message and a file.")
      const one = commit(subject, "Linh", now(), [repo.branches[repo.branch]], changed)
      for (const path of chosen) committed[path] = files[path]
      commits.unshift(one)
      ahead().unshift(one)
      repo.branches[repo.branch] = one.id
      showProject()
    },
    plan: () => ahead().length ? { commit: ahead()[0].id, count: ahead().length, target: `origin/${repo.branch}`, isNew: !(`origin/${repo.branch}` in repo.remotes), commits: ahead().map(one => one.subject) } : { text: `origin has every commit of ${repo.branch}.` },
    push: () => { repo.remotes[`origin/${repo.branch}`] = repo.branches[repo.branch]; repo.ahead[repo.branch] = []; showProject() },
    pull: () => ({ note: repo.remotes[`origin/${repo.branch}`] ? `${repo.branch} has everything that origin has.` : `${repo.branch} is not on origin yet.` }),
    fetch: () => ({ note: "Nothing new on origin." }),
    branches: () => ({ head: repo.branch, current: repo.branch, operation: null, isRunning: scripts.some(one => one.state === "running"),
      branches: [...Object.entries(repo.branches).map(([name, id]) => ({ name, reference: `refs/heads/${name}`, date: commitOf(id).date, new: 0, isCurrent: name === repo.branch, isRemote: false, hasLocal: false })),
        ...Object.entries(repo.remotes).map(([name, id]) => ({ name, reference: `refs/remotes/${name}`, date: commitOf(id).date, new: 0, isCurrent: false, isRemote: true, hasLocal: name.slice(7) in repo.branches }))] }),
    switch: ({ reference }) => { const name = reference.replace(/^refs\/(heads|remotes\/origin)\//, ""); repo.branches[name] ??= repo.remotes[`origin/${name}`]; repo.branch = name; showProject() },
    newBranch: ({ name, reference }) => {
      if (!/^[\w./-]+$/.test(name) || name in repo.branches) refuse(name in repo.branches ? `A branch named ${name} is there already.` : "A branch has no such name.")
      repo.branches[name] = reference ? repo.branches[reference.replace("refs/heads/", "")] ?? repo.remotes[reference.replace("refs/remotes/", "")] : repo.branches[repo.branch]
      repo.branch = name
      showProject()
      return { note: `On ${name} now` }
    },
    rename: ({ name, reference }) => {
      const old = reference.replace("refs/heads/", "")
      if (!/^[\w./-]+$/.test(name) || name in repo.branches) refuse("A branch cannot get this name.")
      repo.branches[name] = repo.branches[old]
      delete repo.branches[old]
      if (repo.ahead[old]) { repo.ahead[name] = repo.ahead[old]; delete repo.ahead[old] }
      if (repo.branch === old) repo.branch = name
      showProject()
    },
    deleteBranch: ({ reference }) => { const name = reference.replace("refs/heads/", ""); if (name === "main") refuse("main stays: the pull requests go there."); delete repo.branches[name]; return { note: `${name} is deleted` } },
    merge: ({ reference }) => ({ title: "Nothing is merged here", text: `The Mac of this page is played. On yours, VibeDiff merges ${reference.replace(/^refs\/(heads|remotes)\//, "")} into ${repo.branch} and shows what came of it.` }),
    rebase: ({ reference }) => ({ title: "Nothing is rebased here", text: `The Mac of this page is played. On yours, VibeDiff puts the commits of ${repo.branch} on top of ${reference.replace(/^refs\/(heads|remotes)\//, "")}.` }),
    stash: () => ({ title: "Nothing is put aside here", text: "The Mac of this page is played. On yours, the changes go to a stash and the files back to the latest commit." }),
    stashes: () => [],

    attach: ({ tab, cols, terminal }) => {
      attached = { tab, terminal: !!terminal }
      columns = Math.max(20, cols)
      const one = scripts.find(script => `run-${script.name}` === tab)
      if (one) return void showScreen(tab, outputs[one.name].slice(0, one.shown ?? outputs[one.name].length))
      showChat(chatOf(tab))
    },
    detach: () => { attached = null },
    answer: ({ answer: chosen }) => void answer(chatOf(attached.tab), chosen === 1 || chosen === 2),
    send: ({ text: said, pictures }) => {
      const chat = chatOf(attached.tab)
      if (chat.stage === "asks") return false
      if (/^\//.test(said.trim())) return true
      chat.past = null
      chat.items.push({ kind: "you", text: said, ...(pictures.length ? { images: pictures.length } : {}) }, sayNothingIsSent)
      if (chat.stage === "new") chat.stage = "quiet"
      setTimeout(() => showChat(chat), 350)
      return true
    },
    sendNow: () => null,
    outcome: () => ({ text: "This page runs no commands. On your phone, Claude Code takes them.", hasField: true }),
    commands: () => [["clear", "", "Start a new conversation"], ["compact", "[instructions]", "Keep a summary of the conversation"], ["help", "", "What Claude Code can do"], ["model", "[model]", "Choose the model"], ["review", "[pull request]", "Review a pull request"], ["usage", "", "How much of the plan is used"]],
    picture: message => message.url ? bill : `picture-${++number}.png`,
    newChat: ({ continues }) => {
      const id = `chat-${++number}`, last = earlier[0]
      chats.push(continues ? { id, title: last.title, account: chats.at(-1)?.account ?? "main", stage: "quiet", items: copy(last.items) } : { id, title: "New chat", account: chats.at(-1)?.account ?? "main", stage: "new", items: [], past: earlier.map(({ id: was, title, branch, date }) => ({ id: was, title, branch, date })) })
      showProject()
      return id
    },
    begin: ({ tab, resume }) => { const chat = chatOf(tab), old = earlier.find(one => one.id === resume); Object.assign(chat, { past: null, stage: "quiet", ...(old ? { title: old.title, items: copy(old.items) } : {}) }); showAll(chat) },
    close: ({ tab }) => { const at = chats.findIndex(one => one.id === tab); if (at >= 0) { clearTimeout(chats[at].timer); chats.splice(at, 1) } showProject() },
    accounts: ({ tab, asks }) => accounts.map(one => ({ id: one.id, name: one.name, login: asks || one.id === chatOf(tab).account ? one.login : "", tool: one.tool, usage: asks === "usage" || one.id === chatOf(tab).account ? usage[one.id] : [], isCurrent: one.id === chatOf(tab).account })),
    accountChange: ({ tab, account }) => { const chat = chatOf(tab), next = accounts.find(one => one.id === account), old = accounts.find(one => one.id === chat.account); return { title: `Switch to “${next.name}”?`, text: "New chats of this project use it from now on.",
      handOver: chat.items.length ? `${next.name} goes on with a copy of “${chat.title}”, so all of it, with the code in it, is sent with that account. This tab leaves ${old.name}, which keeps the original.` : null } },
    useAccount: ({ tab, account, handsOver }) => {
      const chat = chatOf(tab)
      if (handsOver || !chat.items.length) { chat.account = account; showProject(); return tab }
      const id = `chat-${++number}`
      chats.push({ id, title: "New chat", account, stage: "quiet", items: [] })
      showProject()
      return id
    },

    run: message => {
      const one = scriptOf(message), output = outputs[one.name]
      clearTimeout(one.timer)
      Object.assign(one, { state: "running", status: "", shown: 4 })
      const more = () => {
        one.shown = Math.min(output.length, one.shown + 3)
        if (attached?.tab === `run-${one.name}`) showScreen(attached.tab, output.slice(0, one.shown))
        if (one.shown < output.length) one.timer = setTimeout(more, 350); else if (one.name !== "dev") one.timer = setTimeout(() => endScript(one, "Ended with exit code 0."), 500)
      }
      one.timer = setTimeout(more, 500)
      showScripts()
      showProject()
      return `run-${one.name}`
    },
    stop: message => void endScript(scriptOf(message), "Stopped."),

    pullDiff: ({ pull, path, whole }) => { const [old, next] = pullChange(pullOf(pull), path); return { more: 0, ...change(old, next, path, whole) } },
    pullText: ({ pull, thread }) => { const one = pullOf(pull); return thread ? `Look at the comment on src/cart.ts:15 of pull request #${one.number}: “Should the discount be rounded before it is taken off?” ` : `Review pull request #${one.number} “${one.title}” (${one.head} into ${one.base}), https://github.com/coffee/shop/pull/${one.number} ` },
    review: ({ pull, answer: verdict, text: said }) => {
      const one = pullOf(pull), mine = one.reviewers.find(([name]) => name === "linh")
      if (verdict === "approve") { one.approved = true; one.blocker = null; one.status = "Approved by you"; one.checks.forEach(check => { check[1] = "passed" }); if (mine) mine[1] = "approved" } else if (verdict === "changes") { one.approved = false; one.status = "You requested changes"; if (mine) mine[1] = "changes requested" } else if (mine?.[1] === "waiting") { mine[1] = "commented"; one.status = "You commented" }
      one.activity.push({ author: "linh", date: now(), what: verdict === "approve" ? "approved" : verdict === "changes" ? "requested changes" : said ? "" : "reviewed", body: said ? prose(said) : [], lines: [] })
      if (verdict !== "comment" && one.group === 0) one.group = 1
      lookAgain()
      showProject()
    },
    reply: ({ pull, thread, text: said }) => { pullOf(pull).activity.find(one => one.thread?.id === thread).thread.comments.push({ author: "linh", date: now(), body: prose(said) }); lookAgain() },
    resolve: ({ pull, thread, isResolved }) => { pullOf(pull).activity.find(one => one.thread?.id === thread).thread.isResolved = isResolved; lookAgain() },
    mergePull: ({ pull }) => { const one = pullOf(pull); one.merged = true; one.activity.push({ author: "linh", date: now(), what: "merged", body: [], lines: [] }); lookAgain(); showProject() },

    issueState: ({ number: key, state }) => { issueOf(key).state = state; lookAgain() },
    issueComment: ({ number: key, text: said }) => { issueOf(key).comments.push({ author: "linh", date: now(), body: [{ blocks: prose(said) }] }); lookAgain() },
    issueText: ({ number: key }) => { const one = issueOf(key); return `Linear issue ${one.number} “${one.title}”, https://linear.app/coffee-shop/issue/${one.number} ` },
  }

  /// What the page says without waiting for an answer: the keys of a terminal, and that it is still there.
  function hears(message) {
    if (message.do === "ping") return tell("here")
    if (message.do === "size") { columns = Math.max(20, message.cols); const chat = chats.find(one => one.id === attached?.tab); if (chat && attached.terminal) showChat(chat) }
    if (message.do !== "key" || !attached) return
    const chat = chats.find(one => one.id === attached.tab), script = scripts.find(one => `run-${one.name}` === attached.tab)
    if (script && message.text === "\x03" && script.state === "running") return endScript(script, "Stopped.")
    if (!chat) return
    if (chat.stage === "works" && message.text === "\x1b") { chat.items.push({ kind: "note", text: "Interrupted" }); return finish(chat, false) }
    if (chat.stage !== "asks") return
    if (message.key === "up" || message.key === "down") { chat.choice = (chat.choice + (message.key === "up" ? 2 : 1)) % 3; return showChat(chat) }
    const chosen = message.text === "\r" ? chat.choice + 1 : message.text === "\x1b" ? 3 : Number(message.text)
    if (chosen >= 1 && chosen <= 3) answer(chat, chosen < 3)
  }

  // The website around the page: it is told which of its three words fits what is on screen, and can ask for one of them

  let told = null
  function noteStep() {
    setTimeout(() => {
      const shown = id => { const part = document.getElementById(id); return part && !part.hidden && !document.getElementById("project").hidden }
      const step = shown("changes") || shown("diff") ? "review" : shown("chat") && chats[0] && attached?.tab === chats[0].id ? chats[0].stage === "asks" ? "asks" : "works" : ""
      if (step !== told && parent !== window) parent.postMessage({ vibediff: "phone", step: told = step }, "*")
    }, 80)
  }
  addEventListener("DOMContentLoaded", () => new MutationObserver(noteStep).observe(document.body, { subtree: true, attributes: true, attributeFilter: ["hidden"] }))
  addEventListener("message", event => {
    if (event.source !== parent || event.data?.vibediff !== "phone") return
    const go = event.data.go, chat = chats[0], press = find => document.querySelector(find)?.click()
    if (go === "asks" || !chat) return location.reload()
    for (const dialog of document.querySelectorAll("dialog[open]")) dialog.close()
    if (go === "works") { press("[data-area=chat]"); press("#to-talk:not([hidden])"); setTimeout(() => answer(chat, true), 200) }
    if (go === "review") { answer(chat, true, true); press("[data-area=changes]"); setTimeout(() => press("#files li > button:not(.check)"), 250) }
  })
})()
