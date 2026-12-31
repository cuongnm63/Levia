"use strict"

// What a project has besides its changes and chats: files, branches, commits, scripts, pull requests and issues.

const icon = (name, look = "") => {
  const picture = document.createElementNS("http://www.w3.org/2000/svg", "svg"), use = document.createElementNS("http://www.w3.org/2000/svg", "use")
  picture.setAttribute("class", `icon ${look}`)
  picture.setAttribute("aria-hidden", "true")
  use.setAttribute("href", `#i-${name}`)
  picture.append(use)
  return picture
}
const press = (title, look, work) => { const button = make("button", look, title); button.onclick = work; return button }
/// As the texts of this page are written.
const sentence = text => text.slice(0, 1) + text.slice(1).replace(/ [A-Z](?=[a-z])/g, letter => letter.toLowerCase())
const count = (number, one, many = `${one}s`) => `${number} ${number === 1 ? one : many}`

function ago(date) {
  const seconds = Math.max(0, Date.now() / 1000 - date)
  for (const [length, unit] of [[31536000, "y"], [2592000, "mo"], [604800, "w"], [86400, "d"], [3600, "h"], [60, "min"]]) if (seconds >= length) return `${Math.floor(seconds / length)} ${unit}`
  return "now"
}

/// A row of a list: what it is, more about it, and what stands at its end.
function line(title, detail, end, work, before) {
  const row = make("li"), button = make("button"), what = make("span", "what")
  what.append(make("strong", "", title))
  if (detail) what.append(...[detail].flat().map(one => typeof one === "string" ? make("span", "", one) : one))
  if (before) button.append(before)
  button.append(what, ...[end ?? []].flat().map(one => typeof one === "string" ? make("span", "side", one) : one))
  button.onclick = work
  row.append(button)
  return row
}

/// Asks for a text. Each action is its title, what it does with the text and the box, and whether it is the usual one; the dialog stays open while that fails.
function write({ title, detail = "", text = "", hint = "", box = "", isLong = true, mayBeEmpty = false, actions }) {
  const dialog = $("write"), field = dialog.querySelector("textarea"), check = dialog.querySelector("label"), input = check.querySelector("input")
  dialog.querySelector("h2").textContent = title
  dialog.querySelector("p").textContent = detail
  field.value = text
  field.placeholder = hint
  field.setAttribute("aria-label", hint || title)
  field.rows = isLong ? 5 : 1
  check.hidden = !box
  check.querySelector("span").textContent = box
  input.checked = false
  const buttons = actions.map(([name, work, isMain, needsText = !mayBeEmpty]) => {
    const button = press(name, isMain ? "main" : "", async () => {
      buttons.forEach(one => { one.disabled = true })
      try {
        if (await work(field.value.trim(), input.checked) !== false) dialog.close()
      } catch (error) { note(error.message, "error") }
      update()
    })
    button.type = "button"
    button.update = () => { button.disabled = needsText && !field.value.trim() }
    return button
  })
  const update = () => buttons.forEach(one => one.update())
  update()
  field.oninput = update
  field.onkeydown = event => { if (!isLong && event.key === "Enter" && !event.isComposing) { event.preventDefault(); buttons.at(-1).click() } }
  $("write-actions").replaceChildren(...buttons)
  $("write-end").onclick = () => dialog.close()
  dialog.showModal()
  field.focus()
}

// What is on screen, so that the Mac keeps it up to date

const look = { told: null }

function tellLook(shown = [], stack = []) {
  const on = name => shown.some(one => one.view === name)
  const next = document.hidden ? {} : { list: ["pulls", "issues", "scripts"].find(on), pull: stack.findLast(one => one.pull)?.pull, issue: stack.findLast(one => one.issue)?.issue }
  if (next.list === undefined && side === "script" && on("chat")) next.list = "scripts"
  const text = JSON.stringify(next)
  if (text === (look.told ?? "{}") || !path) return
  look.told = text
  ask("look", next).catch(() => { look.told = null })
}
function lookAgain() {
  look.told = null
  render()
}
document.addEventListener("visibilitychange", () => { if (project) render() })

const known = {}
function seen(what, value) {
  known[what] = value
  ;({ pulls: showPulls, pull: () => { showPull(); showTalks() }, issues: showIssues, issue: showIssue, scripts: showScripts })[what]?.()
}

function forgetParts() {
  for (const name in known) delete known[name]
  tree.folders.clear()
  tree.open.clear()
  tree.shown = null
  tree.isOld = true
  endFind()
  options.folder = ""
  for (const id of ["tree", "commits"]) $(id).replaceChildren()
  for (const id of ["pulls", "issues", "scripts"]) $(id).querySelector(".scroll").replaceChildren(make("p", "empty", "Loading"))
  $("states").replaceChildren()
  for (const one of [pullSearch, issueSearch]) one.end()
  pullTab = "open"
  merged = foundIssues = null
  commits.length = 0
  issueTab = null
  if (side !== "chats") { side = "chats"; script = null }
  for (const name in lastTab) delete lastTab[name]
}

// The files

const tree = { folders: new Map(), open: new Set(), shown: null, isOld: true }
let treeTimer = 0

function showCode() {
  if (!tree.isOld || !project) return
  tree.isOld = false
  loadFolders(["", ...tree.open]).catch(() => { tree.isOld = true })
}
function codeChanged() {
  tree.isOld = true
  clearTimeout(treeTimer)
  treeTimer = setTimeout(() => { if (!$("code").hidden) showCode() }, 700)
}

async function loadFolders(paths) {
  const mine = path, found = await ask("folders", { paths })
  if (mine !== path) return
  for (const one in found) tree.folders.set(one, found[one])
  showTree()
}

function showTree() {
  const rows = []
  const add = (folder, depth) => {
    for (const [name, isFolder, mark, isIgnored, isExcluded] of tree.folders.get(folder) ?? []) {
      const own = folder ? `${folder}/${name}` : name, isOpen = isFolder && tree.open.has(own)
      const row = make("li", `${own === tree.shown ? "shown" : ""}${isIgnored ? " ignored" : ""}`), button = make("button")
      button.style.paddingLeft = `${12 + Math.min(depth, 12) * 16}px`
      button.append(make("i", isFolder ? isOpen ? "open" : "closed" : ""), fileIcon(isExcluded ? "/" : own, isFolder, isOpen), make("span", "", name))
      if (mark) button.append(isFolder ? make("b", "dot") : markOf(mark))
      if (isFolder) button.setAttribute("aria-expanded", isOpen)
      button.onclick = () => isFolder ? toggle(own) : openFile(own, "code")
      row.append(button, dots(name, () => fileChoices(own, isFolder), "Actions for"))
      rows.push(row)
      if (isOpen) add(own, depth + 1)
    }
  }
  add("", 0)
  $("tree").replaceChildren(...rows)
  $("tree-empty").hidden = rows.length > 0
  $("tree-empty").textContent = project?.problem ?? "No files"
}

function toggle(folder) {
  tree.shown = null
  if (tree.open.delete(folder)) return showTree()
  tree.open.add(folder)
  if (tree.folders.has(folder)) showTree()
  attempt(loadFolders([folder]))
}

/// Opens everything above it, so that it can be seen.
async function reveal(target, isFolder) {
  const parts = target.split("/")
  if (!isFolder) parts.pop()
  parts.forEach((_, index) => tree.open.add(parts.slice(0, index + 1).join("/")))
  tree.shown = target
  await loadFolders(["", ...tree.open])
  $("tree").querySelector(".shown")?.scrollIntoView({ block: "center" })
}

// A new file, another name, and into the Trash

function fileChoices(own, isFolder) {
  const name = own.split("/").pop()
  choose([[name], ...(isFolder ? [["New file here", () => newFile(own)], ["New folder here", () => newFolder(own)]] : []), ["Rename", () => renameFile(own)], ["Copy path", () => copyText(own)], ["Delete", () => deleteFile(own, isFolder)]])
}
const isIn = (one, folder) => one === folder || one.startsWith(`${folder}/`)
/// `after`: the path that is `old` until now, or null when it is gone.
async function followFile(old, after) {
  for (const one of [...tree.open]) if (isIn(one, old)) { tree.open.delete(one); if (after) tree.open.add(after + one.slice(old.length)) }
  for (const one of [...tree.folders.keys()]) if (isIn(one, old)) tree.folders.delete(one)
  const isShown = shownStack().some(one => one.view === "file" && isIn(one.path, old))
  if (!isShown) return
  if (after) openFile(after + file.slice(old.length), "code"); else back("file")
}
const newFile = (folder = "") => write({ title: "New file", detail: `In ${folder || "the top folder"}. A name such as tests/cart.ts makes the folder too.`, hint: "Name", isLong: false, actions: [["Create", async name => {
  const made = await ask("createFile", { path: folder, name })
  await reveal(made)
  openFile(made, "code")
  note("Created", "done")
}, true]] })
const newFolder = (folder = "") => write({ title: "New folder", detail: `In ${folder || "the top folder"}.`, hint: "Name", isLong: false, actions: [["Create", async name => {
  await reveal(await ask("createFolder", { path: folder, name }), true)
  note("Created", "done")
}, true]] })
const renameFile = own => write({ title: `Rename “${own.split("/").pop()}”`, detail: "What imports or names it is not changed.", text: own.split("/").pop(), hint: "New name", isLong: false, actions: [["Rename", async name => {
  if (name === own.split("/").pop()) return
  const after = await ask("renameFile", { path: own, name })
  await followFile(own, after)
  await reveal(after)
  note("Renamed", "done")
}, true]] })
async function deleteFile(own, isFolder) {
  if (!await question(`Delete “${own.split("/").pop()}”?`, isFolder ? "The folder goes to the Trash of the Mac with everything in it." : "It goes to the Trash of the Mac.", "Delete")) return
  await attempt((async () => {
    await ask("deleteFile", { path: own })
    await followFile(own, null)
    await loadFolders(["", ...tree.open])
    note("Deleted", "done")
  })())
}
$("new-file").onclick = () => choose([["New file", () => newFile(), null, fileIcon("", false)], ["New folder", () => newFolder(), null, fileIcon("", true)]])

let finding = null, findNumber = 0
function beginFind(kind) {
  finding = kind
  $("finders").hidden = true
  $("finder").hidden = false
  $("find").value = ""
  $("find").placeholder = kind === "text" ? "Text in all files" : "Name of a file or folder"
  $("find-options").hidden = kind !== "text"
  showPlace()
  $("find").setAttribute("aria-label", $("find").placeholder)
  $("find").focus()
  showFound([])
}
function endFind() {
  finding = null
  findNumber++
  $("finders").hidden = false
  $("finder").hidden = $("found").hidden = $("find-options").hidden = true
  $("tree").hidden = false
}
function showFound(paths) {
  const hasText = $("find").value.trim() !== ""
  $("found").hidden = !hasText
  $("tree").hidden = hasText
  $("found").replaceChildren(...paths.map(one => {
    const parts = one.replace(/\/$/, "").split("/"), name = parts.pop(), target = one.replace(/\/$/, "")
    const isFolder = one.endsWith("/"), at = Number(/:(\d+)$/.exec($("find").value.trim())?.[1]) || null
    return line(name, parts.join("/"), null, () => isFolder ? (endFind(), attempt(reveal(target, true))) : openFile(target, "code", at), fileIcon(target, isFolder))
  }), ...(hasText && !paths.length ? [make("li", "empty", "No such file or folder")] : []))
}

/// How Find in Files searches, kept until the next project.
const options = { matchesCase: false, wholeWords: false, isRegex: false, folder: "" }
for (const button of document.querySelectorAll("[data-option]")) button.onclick = () => { options[button.dataset.option] = !options[button.dataset.option]; showPlace(); $("find").oninput() }
function showPlace() {
  for (const button of document.querySelectorAll("[data-option]")) button.setAttribute("aria-pressed", options[button.dataset.option])
  $("find-place").textContent = options.folder ? `In ${options.folder}` : "In project"
  $("find-place").setAttribute("aria-pressed", !!options.folder)
}
$("find-place").onclick = () => {
  const folders = [...tree.folders].flatMap(([folder, entries]) => entries.filter(([, isFolder]) => isFolder).map(([name]) => folder ? `${folder}/${name}` : name)).sort()
  const choice = (title, folder) => [title, () => { options.folder = folder; showPlace(); $("find").oninput() }]
  choose([["Search in"], choice("Whole project", ""), ...folders.slice(0, 200).map(one => choice(one, one))])
}

function showLines({ files, hasMore }) {
  const lines = files.reduce((sum, [, some]) => sum + some.length, 0)
  $("found").hidden = false
  $("tree").hidden = true
  $("found").replaceChildren(make("li", "hint", lines ? `${hasMore ? "The first " : ""}${count(lines, "line")} in ${count(files.length, "file")}` : "Not found"), ...files.flatMap(([file, some]) => [
    fileLine(file, null, () => openFile(file, "code")),
    ...some.map(([number, runs]) => {
      const row = make("li", "match"), button = press("", "", () => openFile(file, "code", number))
      button.append(make("span", "", String(number)), codeOf(runs))
      row.append(button)
      return row
    }),
  ]))
}
let findTimer = 0
$("find").oninput = () => {
  const number = ++findNumber, text = $("find").value.trim()
  clearTimeout(findTimer)
  if (!text) return showFound([])
  findTimer = setTimeout(async () => {
    try {
      const found = await (finding === "text" ? ask("search", { text, ...options }) : ask("find", { text }))
      if (number !== findNumber) return
      $("code-scroll").scrollTop = 0
      if (finding === "text") showLines(found); else showFound(found)
    } catch (error) { if (number === findNumber) $("found").replaceChildren(make("li", "empty", error.message)) }
  }, finding === "text" ? 250 : 120)
}
$("finder").onsubmit = event => { event.preventDefault(); if (finding !== "text") $("found").querySelector("button")?.click(); $("find").blur() }
$("find-file").onclick = () => beginFind("files")
$("find-text").onclick = () => beginFind("text")
$("find-end").onclick = endFind

// One file

let file = null, fileLineNumber = null, fileNumber = 0, isRead = true

/// `at`: a line to begin with, from 1.
function openFile(target, after, at = null) {
  if (isWide.matches && !after) goToArea("code")
  const place = { view: "file", key: `file ${target}`, path: target }
  place.fill = () => {
    file = target
    fileLineNumber = at
    endLookFor("file")
    showPath("file", target)
    $("file-rows").replaceChildren()
    $("file-text").hidden = $("file-look").hidden = $("file-empty").hidden = true
    $("file-scroll").scrollTop = 0
    loadFile()
  }
  // It can have changed since.
  delete filled.file
  open(place, after ?? shownStack().at(-1).view)
}
function goToArea(name) { area = lastArea = name; stacks[name] = [{ view: name }] }

async function loadFile() {
  const number = ++fileNumber
  let value
  try { value = await ask("file", { path: file }) } catch (error) { value = { message: error.message } }
  if (number !== fileNumber) return
  $("file-changes").disabled = !project.files.some(([one]) => one === file)
  $("file-empty").hidden = !value.message
  $("file-empty").textContent = value.message ?? ""
  if (value.message) return
  $("file-rows").replaceChildren(...value.rows.map(diffRow), ...moreRows(value.more))
  $("file-look").hidden = !value.blocks
  $("file-text").replaceChildren(...(value.blocks ?? []).map(block))
  showLook()
  if (!fileLineNumber) return
  const row = $("file-rows").children[fileLineNumber - 1]
  if (!row || value.more && fileLineNumber > value.rows.length) return note(`Line ${fileLineNumber} is only shown on the Mac`)
  row.classList.add("here")
  row.scrollIntoView({ block: "center" })
}
function showLook() {
  const reads = isRead && !fileLineNumber && !$("file-look").hidden
  $("file-text").hidden = !reads
  $("file-rows").hidden = reads
  $("file-look").textContent = reads ? "Show code" : "Read"
}
$("file-look").onclick = () => { isRead = $("file-text").hidden; fileLineNumber = null; endLookFor("file"); showLook() }
$("file-ask").onclick = () => toClaude(mention(file))
$("file-changes").onclick = () => openChange(file, "file")

// Text in the file or diff on screen, as Find in File on the Mac

const lookFors = {}
for (const name of ["file", "diff"]) {
  const bar = make("form", "look-bar"), field = make("input"), state = make("span", "count"), one = { bar, field, state, ranges: [], at: 0 }
  Object.assign(field, { type: "search", placeholder: "Find in this file", autocomplete: "off", spellcheck: false, enterKeyHint: "search", oninput: () => lookFor(name) })
  field.setAttribute("autocapitalize", "off")
  field.setAttribute("aria-label", field.placeholder)
  const step = (title, label, by) => { const button = press(title, "", () => stepTo(name, one.at + by)); button.type = "button"; button.setAttribute("aria-label", label); return button }
  const end = press("Done", "quiet", () => endLookFor(name))
  end.type = "button"
  bar.append(field, state, step("↑", "Previous match", -1), step("↓", "Next match", 1), end)
  bar.onsubmit = event => { event.preventDefault(); stepTo(name, one.at + 1) }
  bar.hidden = true
  $(name).querySelector("header").after(bar)
  $(name).querySelector(".look-for").onclick = () => {
    if (!bar.hidden) return endLookFor(name)
    // Only the code can be searched, not the Markdown as it reads.
    if (name === "file" && !$("file-text").hidden) $("file-look").click()
    bar.hidden = false
    field.focus()
    field.select()
    lookFor(name)
  }
  lookFors[name] = one
}

function endLookFor(name) {
  const one = lookFors[name]
  one.bar.hidden = true
  one.ranges = []
  paintFound(one)
}

/// Also after the text changed: `isAgain` keeps the place.
function lookFor(name, isAgain = false) {
  const one = lookFors[name], text = one.field.value
  if (one.bar.hidden) return
  one.ranges = []
  if (text.trim()) {
    // Case counts only with a capital letter, as on the Mac.
    const pattern = new RegExp(text.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&"), text === text.toLowerCase() ? "giu" : "gu")
    for (const code of $(`${name}-rows`).querySelectorAll("code")) {
      for (const match of code.textContent.matchAll(pattern)) one.ranges.push(rangeIn(code, match.index, match.index + match[0].length))
      if (one.ranges.length >= 2000) break
    }
  }
  stepTo(name, isAgain ? one.at : 0, isAgain)
}

function rangeIn(code, start, end) {
  const range = document.createRange(), walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT)
  let before = 0, hasStart = false
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const after = before + node.length
    if (!hasStart && start < after) { range.setStart(node, start - before); hasStart = true }
    if (end <= after) { range.setEnd(node, end - before); break }
    before = after
  }
  return range
}

function stepTo(name, at, isQuiet = false) {
  const one = lookFors[name], many = one.ranges.length
  one.at = many ? (at + many) % many : 0
  one.state.textContent = many ? `${one.at + 1}/${many}` : one.field.value.trim() ? "0" : ""
  paintFound(one)
  if (many && !isQuiet) one.ranges[one.at].startContainer.parentElement.closest("code").parentElement.scrollIntoView({ block: "center" })
}

function paintFound({ ranges, at }) {
  if (!globalThis.Highlight) return
  CSS.highlights.set("found", new Highlight(...ranges))
  CSS.highlights.set("found-here", new Highlight(...ranges.slice(at, at + 1)))
}

// More

function showMore() {
  const rows = [line(sentence(project.requests), "", project.waiting ? `${project.waiting} waiting for you` : "", () => open({ view: "pulls" }, "more"), icon("pull"))]
  if (project.hasIssues) rows.push(line("Linear", "", "", () => open({ view: "issues" }, "more"), icon("issue")))
  if (project.hasScripts) rows.push(line("Scripts", "", project.running ? `${project.running} running` : "", () => open({ view: "scripts" }, "more"), icon("script")))
  if (project.terminals) rows.push(line("Terminals", "", project.terminals.length ? String(project.terminals.length) : "", () => showSide("terminals"), icon("terminal")))
  rows.push(line("Git log", "", "", openLog, icon("log")))
  const text = JSON.stringify([project.requests, project.waiting, project.hasIssues, project.hasScripts, project.running, project.terminals?.length])
  if ($("places").dataset.text === text) return
  $("places").dataset.text = text
  $("places").replaceChildren(...rows)
}

// The log

const commits = []
let showsAll = true, logNumber = 0

function openLog() {
  open({ view: "log" }, "more")
  loadLog()
}
async function loadLog(isMore = false) {
  const number = ++logNumber
  if (!isMore) commits.length = 0
  try {
    const found = await ask("log", { skip: commits.length, all: showsAll })
    if (number !== logNumber) return
    // Something was committed in the meantime, and the lines would not meet.
    if (found.commits.some(({ id }) => commits.some(one => one.id === id))) return loadLog()
    commits.push(...found.commits)
    $("commits").replaceChildren(...commits.map(one => {
      const about = make("span", "about", `${one.author}, ${ago(one.date)}`)
      about.append(...namesOf(one))
      const row = line(one.subject, [about], null, () => openCommit(one), lanesOf(one.lanes))
      row.title = [one.subject, ...one.names.map(([name]) => name)].join("\n")
      return row
    }), ...(commits.length ? [] : [make("li", "empty", "No commits yet")]))
    $("log-more").hidden = !found.hasMore
  } catch (error) { note(error.message, "error") }
}
$("log-more").onclick = () => loadLog(true)

const nameKinds = ["branch", "tag", "remote"]
const namesOf = one => (one.names ?? []).toSorted((a, b) => nameKinds.indexOf(a[1]) - nameKinds.indexOf(b[1])).map(([name, kind]) => make("em", kind, name))

const svg = (name, values) => {
  const part = document.createElementNS("http://www.w3.org/2000/svg", name)
  for (const [key, value] of Object.entries(values)) part.setAttribute(key, value)
  return part
}

/// The lines beside a commit, as the Mac draws them. They meet those of the next row, so every row has this height.
function lanesOf([lane, passing, above, below]) {
  const height = 54, step = 13, most = 7, middle = height / 2, x = lane => 7 + Math.min(lane, most - 1) * step, color = lane => `lane-${lane % 6}`
  const width = (Math.min(Math.max(lane, ...passing, ...above, ...below), most - 1) + 1) * step + 1
  const picture = svg("svg", { class: "lanes", width, height, viewBox: `0 0 ${width} ${height}`, "aria-hidden": "true" })
  const stroke = (lane, d) => picture.append(svg("path", { class: color(lane), d }))
  for (const one of passing) stroke(one, `M${x(one)} 0V${height}`)
  for (const [some, edge] of [[above, 0], [below, height]]) for (const one of some) {
    const half = (middle + edge) / 2
    stroke(one, `M${x(one)} ${edge}C${x(one)} ${half} ${x(lane)} ${half} ${x(lane)} ${middle}`)
  }
  picture.append(svg("circle", { class: color(lane), cx: x(lane), cy: middle, r: 4.5 }))
  return picture
}
$("log-all").onclick = () => {
  showsAll = !showsAll
  $("log-all").setAttribute("aria-pressed", showsAll)
  $("log").querySelector(".scroll").scrollTop = 0
  loadLog()
}

function openCommit(one) {
  const place = { view: "commit-page", key: `commit ${one.id}` }
  place.fill = async () => {
    const box = $("commit-page").querySelector(".scroll")
    $("commit-name").textContent = one.subject
    $("commit-place").textContent = `${one.short}, ${one.author}, ${ago(one.date)}`
    box.replaceChildren()
    try {
      const { text, files } = await ask("commitFiles", { commit: one.id }), paths = () => files.map(([file]) => file), rows = make("ul", "list")
      if (filled["commit-page"] !== place.key) return
      rows.append(...files.map(([file, mark]) => fileLine(file, markOf(mark), () => open(changePlace(file, `commit ${one.id}`, "commitDiff", { commit: one.id }, paths), "commit-page"))))
      const names = make("p", "names")
      names.append(...namesOf(one))
      box.replaceChildren(...(one.names?.length ? [names] : []), ...(text && text !== one.subject ? [make("pre", "said", text)] : []), rows)
    } catch (error) { box.replaceChildren(make("p", "empty", error.message)) }
  }
  open(place, "log")
}
function fileLine(file, end, work) {
  const parts = file.split("/")
  const row = line(parts.pop(), parts.join("/"), end, work, fileIcon(file))
  row.className = "names-first"
  return row
}

// Scripts

function showScripts() {
  const groups = known.scripts ?? [], box = $("scripts").querySelector(".scroll")
  const rows = groups.flatMap(group => [make("li", "group", group.side ? `${group.name}, ${group.side}` : group.name), ...group.scripts.map(one => {
    const title = make("span", "what"), row = make("li"), main = make("button"), isOn = one.state === "running" || one.state === "stopping"
    title.append(make("strong", "", one.name), make("span", one.state === "failed" ? "minus" : "", one.state && one.state !== "running" ? one.status : one.command))
    if (one.state) main.append(make("i", `state ${one.state}`))
    main.append(title)
    main.onclick = () => one.state ? showSide("script", { script: one }) : askToRun(one)
    const act = press("", `act ${isOn ? "stop" : "run"}`, () => isOn ? stopScript(one) : runScript(one))
    act.setAttribute("aria-label", `${isOn ? "Stop" : "Run"} ${one.name}`)
    row.append(main, act)
    return row
  })])
  const list = make("ul", "list")
  list.append(...rows)
  box.replaceChildren(list, ...(rows.length ? [] : [make("p", "empty", "No scripts")]))
  if (side === "script") {
    const now = groups.flatMap(group => group.scripts).find(one => one.name === script.name && one.folder === script.folder && one.isFile === script.isFile)
    if (now) script = now
    showScript()
    showTabs()
  }
}
const scriptID = ({ name, folder, isFile }) => ({ name, folder, isFile })
async function askToRun(one) { if (await question(`Run “${one.name}”?`, one.command, "Run")) runScript(one) }
const runScript = (one, again = false) => attempt(ask("run", { ...scriptID(one), again }).then(tab => { if (!again) showSide("script", { script: { ...one, tab, state: "running" } }) }))
const stopScript = one => attempt(ask("stop", scriptID(one)))

function showScript() {
  const act = $("side-act"), isOn = script?.state === "running" || script?.state === "stopping"
  act.hidden = side !== "script"
  $("side-place").textContent = side === "script" ? script.status ?? "" : ""
  if (act.hidden) return
  act.textContent = isOn ? "Stop" : "Run again"
  act.onclick = () => isOn ? stopScript(script) : runScript(script, true)
}

/// The field below the header of a list. `work` is called when its text changes, also when it is closed.
function searchOf(name, work) {
  const box = $(`${name}-find`), field = box.querySelector("input"), button = $(`${name}-search`)
  const show = isOn => { box.hidden = !isOn; button.setAttribute("aria-pressed", isOn) }
  const search = { get text() { return field.value.trim() }, end() { show(false); field.value = "" } }
  button.onclick = () => {
    if (box.hidden) { show(true); return field.focus() }
    search.end()
    work()
  }
  field.oninput = work
  field.onkeydown = event => { if (event.key === "Enter" && !event.isComposing) field.blur() }
  return search
}

/// Asks after a pause in typing, and drops the answer to an older question.
function later(work) {
  let timer = 0, number = 0
  return (pause, ...rest) => {
    const mine = ++number
    clearTimeout(timer)
    timer = setTimeout(() => work(() => mine === number, ...rest), pause)
  }
}

// Pull requests

let pullTab = "open"
/// What was merged and fits `text`, once the Mac answered.
let merged = null
const pullSearch = searchOf("pulls", () => { if (pullTab === "merged") findMerged(400); showPulls() })
const askMerged = later(async (isLatest, text) => {
  let value
  try { value = await ask("mergedPulls", { text }) } catch (error) { value = { problem: error.message, groups: [] } }
  if (!isLatest()) return
  merged = { text, ...value }
  showPulls()
})
function findMerged(pause = 0) {
  if (merged?.text !== pullSearch.text) merged = null
  askMerged(pause, pullSearch.text)
}
for (const button of $("pull-tabs").children) button.onclick = () => {
  pullTab = button.dataset.pulls
  $("pulls").querySelector(".scroll").scrollTop = 0
  if (pullTab === "merged") findMerged()
  showPulls()
}
const fits = (text, pull) => { const all = `${pull.label} ${pull.title} ${pull.author}`.toLowerCase(); return text.toLowerCase().split(/\s+/).every(word => all.includes(word)) }

function showPulls() {
  if (!known.pulls) return
  const isMerged = pullTab === "merged", text = pullSearch.text, value = isMerged ? merged ?? { isLoading: true, groups: [] } : known.pulls
  const groups = value.groups.map(one => ({ ...one, pulls: isMerged ? one.pulls : one.pulls.filter(pull => fits(text, pull)) }))
  for (const button of $("pull-tabs").children) button.setAttribute("aria-selected", button.dataset.pulls === pullTab)
  const box = $("pulls").querySelector(".scroll"), list = make("ul", "list")
  $("pulls-title").textContent = sentence(known.pulls.title)
  for (const group of groups) if (group.pulls.length) {
    list.append(make("li", "group", `${group.title}, ${group.pulls.length}`), ...group.pulls.map(pull => {
      const state = make("span", "status", pull.status)
      state.dataset.is = pull.status
      return line(pull.title, [`${pull.label}, ${pull.author}, ${ago(pull.date)}`, state], null, () => openPull(pull))
    }))
  }
  const said = value.problem ?? (value.isLoading ? isMerged && text ? "Searching" : "Loading" : list.children.length ? "" : text ? `None of yours fits “${text}”` : isMerged ? "None of yours was merged yet" : "Nothing waits for you")
  box.replaceChildren(...(said ? [make("p", list.children.length ? "hint" : "empty", said)] : []), list)
}

let pullPage = "overview"
const pullKey = id => `${id.repository} ${id.number}`
function openPull(pull) {
  const place = { view: "pull", key: `pull ${pullKey(pull.id)}`, pull: pull.id }
  place.fill = () => {
    pullPage = "overview"
    openedAt = null
    opened.clear()
    $("pull-name").textContent = pull.title
    $("pull-place").textContent = `${pull.label}, ${pull.author}`
    $("pull").querySelector(".page").scrollTop = 0
    if (!known.pull || pullKey(known.pull.id) !== pullKey(pull.id)) known.pull = { id: pull.id }
    showPull()
  }
  open(place, "pulls")
}
for (const button of $("pull-pages").children) button.onclick = () => { pullPage = button.dataset.page; $("pull").querySelector(".page").scrollTop = 0; showPull() }

const prose = blocks => { const box = make("div", "claude"); box.append(...blocks.map(block)); return box }
const byline = (author, date, what = "") => { const row = make("p", "by"); row.append(make("strong", "", author), `${what ? ` ${what}` : ""}, ${ago(date)}`); return row }
const chip = (text, is) => { const one = make("span", "status", text); if (is) one.dataset.is = is; return one }

function showPull() {
  const pull = known.pull, box = $("pull").querySelector(".page"), isLoaded = !!pull.commit
  for (const button of $("pull-pages").children) button.setAttribute("aria-selected", button.dataset.page === pullPage)
  $("pull-pages").children[1].textContent = pull.files ? `Files ${pull.files.length}` : "Files"
  $("pull-ask").disabled = $("pull-answer").disabled = $("pull-more").disabled = !isLoaded
  showDock(pull)
  if (!isLoaded) return box.replaceChildren(make("p", "empty", pull.problem ?? "Loading"))
  $("pull-name").textContent = pull.title
  $("pull-place").textContent = `${pull.label}, ${pull.author}`
  openedAt ??= pull.commit
  if (pullPage === "files") {
    const list = make("ul", "list"), paths = () => (known.pull.files ?? []).map(([file]) => file)
    list.append(...(pull.files ?? []).map(([file, mark, added, removed]) => {
      const lines = make("span", "count")
      lines.append(...counts(added, removed))
      return fileLine(file, lines, () => openPullFile(file, paths))
    }))
    return box.replaceChildren(list, ...(pull.files?.length ? [] : [make("p", "empty", pull.files ? "No files" : "Loading")]))
  }
  const about = make("div", "by")
  about.append(face(pull.author), byline(pull.author, pull.date), ...counts(pull.additions, pull.deletions))
  const parts = [make("h2", "", pull.title), about]
  if (pull.problem) parts.push(make("p", "hint", pull.problem))
  if (openedAt !== pull.commit) parts.push(newCommits(pull))
  parts.push(places(pull), facts("Status", [fact(icon("pull"), pull.mergedBy ? `Merged by ${pull.mergedBy}` : pull.state, { is: pull.state }), ...(pull.isApproved ? [fact(icon("check"), "Approved by you", { is: "Approved" })] : [])]))
  if (pull.reviewers.length || pull.canAsk) {
    const rows = pull.reviewers.map(([name, state, isTeam]) => fact(isTeam ? icon("people") : face(name), name, { end: chip(state, state) }))
    parts.push(facts("Reviewers", few("reviewers", rows, 6), ...(pull.canAsk ? [fact(icon("plus"), "Ask someone", { look: "soft", work: () => askPeople(pull) })] : [])))
  }
  if (pull.checks.length) parts.push(facts("Checks", checks(pull)))
  if (pull.merging && !pull.isOwn) parts.push(mergeStep(pull))
  parts.push(pull.body.length ? prose(pull.body) : make("p", "hint", "No description"))
  if (pull.activity.length) parts.push(make("h3", "", "Activity"), ...pull.activity.map(one => one.thread ? threadCard(one.thread) : said(one)))
  if (mergesInDock(pull)) {
    const buttons = make("div", "acts")
    buttons.append(press("Comment", "", review))
    parts.push(buttons)
  }
  keepOpen(box, parts)
}
const openPullFile = (file, paths = () => (known.pull.files ?? []).map(([one]) => one)) => open(changePlace(file, `pull ${pullKey(known.pull.id)}`, "pullDiff", { pull: known.pull.id }, paths), "pull")

/// What was opened by hand stays open when something new comes.
function keepOpen(box, parts) {
  const old = new Map([...box.querySelectorAll("details")].map(one => [one.dataset.is, one.open])), place = box.scrollTop
  box.replaceChildren(...parts)
  for (const one of box.querySelectorAll("details")) if (old.has(one.dataset.is)) one.open = old.get(one.dataset.is)
  box.scrollTop = place
}

/// The commit it had when it was opened, or when the new ones were seen.
let openedAt = null
function newCommits(pull) {
  const box = make("div", "news")
  box.append(make("span", "", "New commits were pushed since you opened this."), press("OK", "", () => { openedAt = pull.commit; showPull() }))
  return box
}

/// The first letter in a color of its own, as on the Mac.
function face(name) {
  const mark = make("i", "face", [...name][0]?.toUpperCase() ?? "")
  mark.style.background = `var(--p${[...new TextEncoder().encode(name)].reduce((sum, byte) => (Math.imul(sum, 31) + byte) >>> 0, 7) % 8 + 1})`
  mark.ariaHidden = true
  return mark
}

function facts(title, ...rows) {
  const box = make("section", "facts-list"), list = make("ul")
  list.append(...rows.flat())
  box.append(make("h3", "", title), list)
  return box
}

/// One line about it: a button with `work`, a link with `url`.
function fact(before, text, { end, is, look = "", work, url } = {}) {
  const row = make("li"), inner = make(work ? "button" : url ? "a" : "div", `fact ${look}`)
  if (work) inner.onclick = work
  if (url && /^https?:/i.test(url)) Object.assign(inner, { href: url, target: "_blank", rel: "noopener noreferrer" })
  if (is) inner.dataset.is = is
  inner.append(before, typeof text === "string" ? make("span", "name", text) : text, ...(end ? [end] : []))
  row.append(inner)
  return row
}

/// What was opened in full, for the pull request on screen.
const opened = new Set()
function few(what, rows, limit) {
  if (rows.length <= limit || opened.has(what)) return rows
  return [...rows.slice(0, limit), fact(icon("more"), `${rows.length - limit} more`, { look: "soft", work: () => { opened.add(what); showPull() } })]
}

/// Where it comes from and goes to, and its issue.
function places(pull) {
  const list = make("ul", "places"), code = text => make("code", "name", text)
  list.append(fact(icon("branch"), code(pull.head), { end: icon("copy"), work: () => copyText(pull.head) }), fact(icon("into"), code(pull.base), { look: "soft" }))
  list.children[0].firstChild.ariaLabel = `Copy the name of the branch ${pull.head}`
  if (pull.issue) {
    const name = make("span", "name")
    name.append(make("small", "", pull.issue.number), pull.issue.title)
    list.append(fact(stateIcon(pull.issue.state), name, { end: make("i", "next"), work: () => openIssue(pull.issue, "issue") }))
  }
  return list
}

/// Each by its name; of many, how they are together and those that did not pass.
function checks(pull) {
  const signs = { passed: "check", failed: "cross", running: "log", skipped: "small" }, all = pull.checks, limit = 5
  const row = ([name, state, url]) => fact(icon(signs[state] ?? "log"), name, { is: state, url, end: chip(state[0].toUpperCase() + state.slice(1), state) })
  if (all.length <= limit || opened.has("checks")) return all.map(row)
  const some = state => all.filter(one => one[1] === state), failed = some("failed"), running = some("running")
  const is = failed.length ? "failed" : running.length ? "running" : "passed", text = is === "passed" ? `${count(some("passed").length, "check")} passed` : `${some(is).length} of ${count(all.length, "check")} ${is}`
  return [fact(icon(signs[is]), text, { is, end: make("i", "next down"), work: () => { opened.add("checks"); showPull() } }), ...[...failed, ...running].slice(0, limit).map(row)]
}

const openPage = url => { if (/^https?:/i.test(url)) Object.assign(make("a"), { href: url, target: "_blank", rel: "noopener noreferrer" }).click() }
async function copyText(text) {
  try { await navigator.clipboard.writeText(text); note(`Copied ${text}`, "done") } catch { note("The browser did not allow copying", "error") }
}
$("pull-more").onclick = () => {
  const { url, head, service } = known.pull
  choose([[`Open on ${service}`, () => openPage(url)], ["Copy link", () => copyText(url)], ["Copy branch name", () => copyText(head)]])
}

function said(one) {
  const card = make("div", one.body.length || one.lines.length ? "card" : "event")
  card.append(byline(one.author, one.date, one.what))
  if (one.body.length) card.append(prose(one.body))
  for (const comment of one.lines) card.append(press(comment.line ? `${comment.path}:${comment.line}` : comment.path, "path", () => openPullFile(comment.path)), prose(comment.body))
  return card
}

/// `isHere`: below its lines in a diff, which need not be shown again.
function threadCard(thread, isHere = false) {
  const card = make("details", "card"), title = make("summary"), code = make("div", "rows")
  card.dataset.is = thread.id
  card.open = !thread.isResolved
  title.append(isHere ? make("strong", "", capital(linesText(thread))) : make("span", "path", `${thread.path.split("/").pop()}:${thread.line}`))
  if (thread.isResolved) title.append(chip("Resolved", "Approved")); else if (thread.isOutdated) title.append(chip("Outdated"))
  code.append(...thread.code.map(([kind, number, text]) => diffRow([kind, number, [text]])))
  card.append(title, ...(isHere ? [] : [code]))
  for (const comment of thread.comments) card.append(byline(comment.author, comment.date), prose(comment.body))
  const buttons = make("div", "acts"), values = { pull: known.pull.id, thread: thread.id }
  buttons.append(press("Reply", "", () => {
    const actions = [["Reply", text => ask("reply", { ...values, text }), true]]
    if (thread.canResolve && !thread.isResolved) actions.unshift(["Reply and resolve", async text => { await ask("reply", { ...values, text }); await ask("resolve", { ...values, isResolved: true }) }])
    write({ title: "Reply", detail: `${thread.path}:${thread.line}`, hint: "Your answer", actions })
  }))
  if (thread.canResolve) buttons.append(press(thread.isResolved ? "Open again" : "Resolve", "", event => { event.target.disabled = true; attempt(ask("resolve", { ...values, isResolved: !thread.isResolved })) }))
  if (!thread.isOutdated && !isHere) buttons.append(press("Show code", "", () => openPullFile(thread.path)))
  buttons.append(press("Ask Claude", "", () => attempt(ask("pullText", values).then(toClaude))))
  card.append(buttons)
  return card
}

// Comments on the lines of a pull request

/// The lines to comment on: `from` and `line`, in the old version if `isOld`.
let picked = null, awaited = null
const lineKey = (isOld, line) => `${isOld ? "old" : "new"} ${line}`
const rowAt = (isOld, line) => $("diff-rows").querySelector(`:scope > [data-line="${lineKey(isOld, line)}"]`)

function pick(next) {
  picked = next
  showPicked()
}

function showPicked() {
  for (const row of $("diff-rows").querySelectorAll(":scope > .picked")) row.classList.remove("picked")
  $("comment-bar").hidden = !picked
  $("comment-bar").previousElementSibling.hidden = !!picked
  if (!picked) return
  const { isOld, from, line } = picked
  for (let one = from; one <= line; one++) rowAt(isOld, one)?.classList.add("picked")
  $("comment-lines").textContent = capital(linesText(picked))
}
const capital = text => text[0].toUpperCase() + text.slice(1)
const linesText = ({ isOld, from, line }) => `${isOld ? "removed " : ""}${from === line ? `line ${line}` : `lines ${from}–${line}`}`

$("diff-rows").onclick = event => {
  const row = event.target.closest("#diff-rows > [data-open]")
  // Text was marked to copy it.
  if (!row || !getSelection().isCollapsed) return
  const [side, number] = row.dataset.line.split(" "), isOld = side === "old", at = Number(number)
  if (picked?.isOld === isOld) {
    if (picked.from === at && picked.line === at) return pick(null)
    const from = Math.min(picked.from, at), line = Math.max(picked.line, at)
    if (at < picked.from || at > picked.line) {
      let isWhole = true
      for (let one = from; one <= line; one++) isWhole &&= !!rowAt(isOld, one)?.hasAttribute("data-open")
      if (isWhole) return pick({ isOld, from, line })
    }
  }
  pick({ isOld, from: at, line: at })
}
$("comment-end").onclick = () => pick(null)
$("comment-write").onclick = () => {
  const mine = change, lines = picked
  write({ title: "Comment", detail: `${mine.path}, ${linesText(lines)}`, hint: "Your comment", actions: [["Comment", async text => {
    awaited = lineKey(lines.isOld, lines.line)
    try { await ask("comment", { ...mine.values, path: mine.path, ...lines, commit: mine.commit, text }) } catch (error) { awaited = null; throw error }
    if (change === mine) pick(null)
    note("Commented", "done")
  }, true]] })
}

/// What was said about the lines on screen, below them.
function showTalks() {
  const box = $("diff-rows"), open = new Map([...box.querySelectorAll(":scope > .card")].map(card => [card.dataset.is, card.open]))
  for (const card of box.querySelectorAll(":scope > .card")) card.remove()
  if (!change?.commit || known.pull?.commit !== change.commit || pullKey(known.pull.id) !== pullKey(change.values.pull)) return
  for (const { thread } of known.pull.activity) {
    if (!thread || thread.isOutdated || thread.path !== change.path) continue
    let after = rowAt(thread.isOld, thread.line)
    if (!after) continue
    while (after.nextElementSibling?.matches(".card")) after = after.nextElementSibling
    const card = threadCard(thread, true)
    if (open.has(thread.id) && thread.isResolved === (box.resolved?.has(thread.id) ?? false)) card.open = open.get(thread.id)
    after.after(card)
    // It comes a moment after it was sent, and can be below what is on screen.
    if (!open.has(thread.id) && awaited === lineKey(thread.isOld, thread.line)) { awaited = null; card.scrollIntoView({ block: "nearest" }) }
  }
  box.resolved = new Set(known.pull.activity.filter(one => one.thread?.isResolved).map(one => one.thread.id))
}

$("pull-ask").onclick = () => attempt(ask("pullText", { pull: known.pull.id }).then(toClaude))
$("pull-answer").onclick = review
function review() {
  const pull = known.pull, send = (answer, text) => ask("review", { pull: pull.id, answer, text, commit: pull.commit })
  const about = `“${pull.title}” in ${pull.id.repository}, at commit ${pull.commit.slice(0, 7)}. ${pull.service} shows this as your review, and tells the author.`
  const actions = [["Comment", text => send("comment", text), true]]
  if (pull.isOpen && !pull.isOwn) {
    actions.unshift(["Request changes", async text => { if (!await question(`Request changes to ${pull.label}?`, about, "Request changes")) return false; await send("changes", text) }],
      ["Approve", async text => { if (!await question(`Approve ${pull.label}?`, about, "Approve")) return false; await send("approve", text); note("Approved", "done") }, false, false])
  }
  write({ title: `Review ${pull.label}`, hint: "What do you think of it?", actions })
}

/// The people and teams that can be asked, those that were chosen, and for which pull request.
let people = null
async function askPeople(pull) {
  const mine = people = { pull, all: null, chosen: new Set() }
  $("people-for").textContent = `${pull.label}, ${pull.title}`
  $("find-person").value = ""
  showPeople()
  $("people").showModal()
  $("people-end").focus()
  try { mine.all = await ask("people", { pull: pull.id }) } catch (error) { mine.problem = error.message }
  if (people === mine) showPeople()
}

function showPeople() {
  const { all, problem, chosen } = people, text = $("find-person").value.trim().toLowerCase()
  const found = (all ?? []).filter(one => `${one.name}\n${one.detail}`.toLowerCase().includes(text))
  const rows = found.slice(0, 200).map(one => {
    const row = line(one.name, one.detail, null, event => {
      if (!chosen.delete(one)) chosen.add(one)
      event.currentTarget.setAttribute("aria-checked", chosen.has(one))
      showChosen()
    }, make("i"))
    row.firstChild.setAttribute("role", "checkbox")
    row.firstChild.setAttribute("aria-checked", chosen.has(one))
    return row
  })
  const empty = problem ?? (!all ? "Loading" : !all.length ? "Nobody else can be asked here" : rows.length ? "" : "Nobody with this name")
  $("people-list").replaceChildren(...rows, ...(empty ? [make("li", "empty", empty)] : []))
  showChosen()
}
function showChosen(isSending = false) {
  const { chosen } = people
  $("people-send").disabled = isSending || !chosen.size
  $("people-send").textContent = isSending ? "Adding" : chosen.size > 1 ? `Add ${chosen.size} reviewers` : chosen.size ? `Add ${[...chosen][0].name}` : "Add reviewer"
}
$("find-person").oninput = showPeople
$("people-end").onclick = () => $("people").close()
$("people").onclick = event => { if (event.target === $("people")) $("people").close() }
$("people-send").onclick = async () => {
  const mine = people, names = [...mine.chosen].map(one => one.name)
  showChosen(true)
  try {
    await ask("askPeople", { pull: mine.pull.id, people: [...mine.chosen].map(({ name, isTeam }) => ({ name, isTeam })) })
    if (people === mine) $("people").close()
    note(`Asked ${names.join(", ")} for a review`, "done")
  } catch (error) { note(error.message, "error") }
  if (people === mine) showChosen()
}

/// The pull request that is being merged.
let merging = null
/// The user's own is merged, and that of somebody else reviewed.
const mergesInDock = pull => !!(pull.isOwn && pull.merging)
function showDock(pull) {
  const { methods = [], blocker } = pull.merging ?? {}, isMerging = merging === pullKey(pull.id), merges = mergesInDock(pull), [name, reason] = $("merge-now").children
  $("pull-people").hidden = !pull.canAsk
  $("pull-answer").hidden = merges
  $("pull-merge").hidden = !merges
  if (!merges) return
  name.textContent = isMerging ? "Merging" : sentence(methods[0][1])
  reason.textContent = isMerging ? "" : blocker ?? ""
  $("merge-now").disabled = $("merge-other").disabled = isMerging || !!blocker
  $("merge-other").hidden = methods.length < 2 || !!blocker
}
const mergeBy = ([method, title, meaning]) => merge(known.pull, method, sentence(title), meaning)
$("merge-now").onclick = () => mergeBy(known.pull.merging.methods[0])
$("merge-other").onclick = () => choose(known.pull.merging.methods.map(one => [sentence(one[1]), () => mergeBy(one), one[2]]))
$("pull-people").onclick = () => askPeople(known.pull)
function mergeStep(pull) {
  const { methods, blocker } = pull.merging, box = make("div", "merge"), isMerging = merging === pullKey(pull.id)
  const buttons = methods.map(([method, title, meaning], index) => {
    const button = press(isMerging && !index ? "Merging" : sentence(title), index ? "" : "main", () => merge(pull, method, sentence(title), meaning))
    button.disabled = isMerging || !!blocker
    return button
  })
  if (blocker && !isMerging) box.append(make("p", "hint", `Cannot be merged now: ${blocker}`))
  box.append(...buttons)
  return box
}
async function merge(pull, method, title, meaning) {
  const failed = pull.checks.some(([, state]) => state === "failed"), running = pull.checks.some(([, state]) => state === "running")
  const text = `“${pull.title}”\nfrom ${pull.head} into ${pull.base} of ${pull.id.repository}, at commit ${pull.commit.slice(0, 7)}.\n\n${meaning} VibeDiff cannot undo it.${failed ? "\n\nSome checks failed." : running ? "\n\nSome checks are still running." : ""}`
  if (merging || !await question(`${title} ${pull.label}?`, text, title)) return
  merging = pullKey(pull.id)
  showPull()
  await attempt(ask("mergePull", { pull: pull.id, method, commit: pull.commit }).then(() => note("Merged", "done")))
  merging = null
  // The project can have been left in the meantime.
  if (known.pull) showPull()
}

// Issues

let issueTab = null
const stateKey = state => `${state.kind} ${state.name}`
function dot(color) {
  const mark = make("i", "color")
  if (/^#[0-9a-f]{3,8}$/i.test(color)) mark.style.background = color
  return mark
}

/// What a search in Linear found, once it answered.
let foundIssues = null, isMine = true
const issueSearch = searchOf("issues", () => { findIssues(400); showIssues() })
const askIssues = later(async (isLatest, text, isMine) => {
  let value
  try { value = { issues: await ask("findIssues", { text, isMine }) } } catch (error) { value = { problem: error.message, issues: [] } }
  if (!isLatest()) return
  foundIssues = value
  showIssues()
})
function findIssues(pause = 0) {
  foundIssues = null
  if (issueSearch.text) askIssues(pause, issueSearch.text, isMine)
}

/// Also finished ones, each with its state.
function showFoundIssues() {
  const box = $("issues").querySelector(".scroll"), list = make("ul", "list"), found = foundIssues
  $("states").hidden = false
  $("states").replaceChildren(...[["Mine", true], ["All", false]].map(([title, mine]) => {
    const button = press(title, "", () => { if (isMine === mine) return; isMine = mine; box.scrollTop = 0; findIssues(); showIssues() })
    button.setAttribute("role", "tab")
    button.setAttribute("aria-selected", mine === isMine)
    return button
  }))
  list.append(...(found?.issues ?? []).map(one => issueRow(one, "found")))
  const text = found?.problem ?? (!found ? "Searching" : found.issues.length ? "" : `No issue${isMine ? " of yours" : ""} fits “${issueSearch.text}”`)
  box.replaceChildren(...(text ? [make("p", "empty", text)] : []), list)
}

function showIssues() {
  if (!known.issues) return
  if (issueSearch.text) return showFoundIssues()
  const value = known.issues, box = $("issues").querySelector(".scroll"), list = make("ul", "list")
  const group = value.groups.find(one => stateKey(one.state) === issueTab) ?? value.groups[0]
  $("states").hidden = !value.groups.length
  $("states").replaceChildren(...value.groups.map(one => {
    const button = press("", "", () => { issueTab = stateKey(one.state); box.scrollTop = 0; showIssues() })
    button.append(stateIcon(one.state), `${one.state.name} ${one.issues.length}`)
    button.setAttribute("role", "tab")
    button.setAttribute("aria-selected", one === group)
    return button
  }))
  list.append(...issueRows(group?.issues ?? []))
  const text = value.problem ?? (value.isLoading ? "Loading" : list.children.length ? "" : "No open issue is assigned to you")
  box.replaceChildren(...(text ? [make("p", list.children.length ? "hint" : "empty", text)] : []), list)
}

const stateIcon = state => {
  const names = { backlog: "backlog", unstarted: "todo", triage: "triage", started: "started", completed: "finished" }, picture = icon(names[state.kind] ?? "canceled")
  // Linear's own colors for the others say nothing.
  if (["triage", "started", "completed"].includes(state.kind) && /^#[0-9a-f]{3,8}$/i.test(state.color)) picture.style.color = state.color
  return picture
}
const isDone = one => ["completed", "canceled", "duplicate"].includes(one.state.kind)
const level = one => icon(`level-${one.priority}`, one.priority === 1 ? "urgent" : "")

/// Below one that has parts, `parts` is how many of them are hidden.
function issueRow(one, after, parts = 0) {
  const isPart = after === "issue" || one.depth > 0, about = make("span"), marks = make("span", "side")
  const where = isPart ? "" : one.parent ? `‹ ${one.parent.title}` : one.project ?? ""
  if (isPart && after !== "issue" || after === "found") about.append(stateIcon(one.state))
  about.append([one.number, after === "found" && !isMine ? one.assignee : "", parts ? count(parts, "sub-issue") : "", where].filter(Boolean).join(" · "))
  marks.append(...one.labels.slice(0, 4).map(([, color]) => dot(color)), after === "issue" ? "" : ago(one.date))
  const row = line(one.title, [about], [marks, ...(after === "issue" && one.assignee ? [face(one.assignee)] : [])], () => openIssue(one, after === "found" ? "issues" : after), after === "issue" ? stateIcon(one.state) : level(one))
  row.className = isDone(one) ? "issue finished" : "issue"
  row.querySelector("button").style.paddingLeft = `${16 + (after === "issue" ? 0 : Math.min(one.depth, 4) * 18)}px`
  return row
}

/// Those whose parts are hidden.
const folded = new Set()
function issueRows(all) {
  let below = Infinity
  return all.flatMap((one, at) => {
    if (one.depth > below) return []
    below = Infinity
    const next = all.findIndex((other, index) => index > at && other.depth <= one.depth), own = all.slice(at + 1, next < 0 ? all.length : next)
    if (!own.length) return [issueRow(one, "issues")]
    const isFolded = folded.has(one.number), row = issueRow(one, "issues", isFolded ? own.length : 0), fold = press("", "fold", () => { if (isFolded) folded.delete(one.number); else folded.add(one.number); showIssues() })
    if (isFolded) below = one.depth
    fold.ariaExpanded = !isFolded
    fold.ariaLabel = `Sub-issues of ${one.number}`
    fold.append(make("i", isFolded ? "next" : "next down"))
    row.append(fold)
    return [row]
  })
}

function openIssue(one, after) {
  const place = { view: "issue", key: `issue ${one.number}`, issue: one.number }
  place.fill = () => {
    $("issue-name").textContent = one.title
    $("issue-place").textContent = one.number
    $("issue").querySelector(".page").scrollTop = 0
    if (known.issue?.number !== one.number) known.issue = { number: one.number }
    showIssue()
  }
  if (after === "issue") shownStack().push(place), render(); else open(place, after)
}

const pictures = new Map()
function picture(url, title) {
  const image = make("img")
  image.alt = title
  if (!pictures.has(url)) {
    if (pictures.size > 30) pictures.delete(pictures.keys().next().value)
    pictures.set(url, ask("picture", { url }))
  }
  pictures.get(url).then(data => { image.src = data }).catch(() => { pictures.delete(url); image.replaceWith(make("p", "hint", `${title} could not be loaded`)) })
  image.onclick = () => image.classList.toggle("large")
  return image
}
const pieces = all => { const box = make("div", "pieces"); box.append(...all.map(one => one.picture ? picture(one.picture, one.title) : prose(one.blocks))); return box }

function showIssue() {
  const issue = known.issue, box = $("issue").querySelector(".page"), isLoaded = !!issue.state
  if (shownStack().findLast(one => one.issue)?.issue !== issue.number) return
  const isOnBranch = new RegExp(`(^|[^a-z0-9])${issue.number}(?![a-z0-9])`, "i").test(project?.branch ?? "")
  for (const name of ["ask", "comment", "more"]) $(`issue-${name}`).disabled = !isLoaded
  $("issue-branch").disabled = !isLoaded || isOnBranch
  $("issue-branch").querySelector("span").textContent = isOnBranch ? "On its branch" : "New branch"
  if (!isLoaded) return box.replaceChildren(make("p", "empty", issue.problem ?? "Loading"))
  $("issue-name").textContent = issue.title
  $("issue-place").textContent = issue.number
  const about = make("div", "by"), parts = []
  about.append(face(issue.creator ?? "Someone"), byline(issue.creator ?? "Someone", issue.created))
  if (issue.parent) {
    const name = make("span", "name")
    name.append(make("small", "", `Sub-issue of ${issue.parent.number}`), issue.parent.title)
    const above = make("ul", "above")
    above.append(fact(icon("above"), name, { work: () => openIssue(issue.parent, "issue") }))
    parts.push(above)
  }
  parts.push(make("h2", "", issue.title), about)
  if (issue.problem) parts.push(make("p", "hint", issue.problem))
  parts.push(issueFacts(issue), issue.body.length ? pieces(issue.body) : make("p", "hint", "No description"))
  if (issue.children.length) {
    const list = make("ul", "list parts"), title = make("h3", "", "Sub-issues")
    title.append(make("small", "", `${issue.children.filter(isDone).length} of ${issue.children.length} done`))
    list.append(...issue.children.map(one => issueRow(one, "issue")))
    parts.push(title, list)
  }
  if (issue.comments.length) parts.push(make("h3", "", "Activity"), ...talks(issue.comments))
  keepOpen(box, parts)
}

/// The issue whose state is being changed.
let changing = null
function issueFacts(issue) {
  const box = make("div", "facts-grid"), isChanging = changing === issue.number, soft = { look: "soft" }
  const wide = section => { section.classList.add("wide"); return section }
  box.append(
    facts("Status", fact(stateIcon(issue.state), isChanging ? "Changing…" : issue.state.name, isChanging ? {} : { end: make("i", "next down"), work: () => chooseState(issue) })),
    facts("Priority", fact(level(issue), issue.priorityName, issue.priority ? {} : soft)),
    facts("Assigned to", issue.assignee ? fact(face(issue.assignee), issue.assignee) : fact(icon("person"), "Nobody", soft)),
    issue.project ? facts("Project", fact(icon("stack"), issue.project)) : facts("Team", fact(icon("people"), issue.team)))
  if (issue.due) box.append(facts("Due", fact(icon("day"), issue.due)))
  if (issue.estimate) box.append(facts("Estimate", fact(icon("estimate"), issue.estimate)))
  if (issue.labels.length) { const labels = wide(facts("Labels", issue.labels.map(([name, color]) => fact(dot(color), name)))); labels.classList.add("labels"); box.append(labels) }
  if (issue.links.length) box.append(wide(facts("Links", issue.links.slice(0, 8).map(([title, url]) => fact(icon("link"), title, { url })))))
  return box
}

function chooseState(issue) {
  choose(issue.states.map(one => [one.name, async () => {
    if (one.id === issue.state.id || changing) return
    changing = issue.number
    showIssue()
    await attempt(ask("issueState", { number: issue.number, state: one.id }).then(() => note(`${issue.number} is ${one.name} now`, "done")))
    changing = null
    showIssue()
  }, one.id === issue.state.id ? make("b", "tick", "✓") : null, stateIcon(one)]))
}

/// Each comment with its answers in one card.
function talks(comments) {
  const cards = []
  for (const one of comments) {
    const who = make("div", "by")
    who.append(face(one.author), byline(one.author, one.date), ...(one.isResolved && !one.isAnswer ? [chip("Resolved", "Approved")] : []))
    if (!one.isAnswer || !cards.length) cards.push(make("div", "card talk"))
    cards.at(-1).append(who, pieces(one.body))
  }
  return cards
}

async function copyIssue({ number, copies }) {
  // Where text can have links it is one, elsewhere it is Markdown.
  const parts = { "text/plain": copies.text, "text/html": copies.html }
  try {
    if (window.ClipboardItem) await navigator.clipboard.write([new ClipboardItem(Object.fromEntries(Object.entries(parts).map(([type, text]) => [type, new Blob([text], { type })])))])
    else await navigator.clipboard.writeText(copies.text)
    note(`Copied ${number} as a link`, "done")
  } catch { note("The browser did not allow copying", "error") }
}
$("issue-more").onclick = () => {
  const issue = known.issue
  choose([["Open in Linear", () => openPage(issue.url)], ["Copy title as link", () => copyIssue(issue)], ["Copy URL", () => copyText(issue.url)], ["Copy number", () => copyText(issue.number)], ["Copy branch name", () => copyText(issue.branch)]])
}
$("issue-branch").onclick = () => newBranch(null, known.issue.branch)
$("issue-ask").onclick = () => attempt(ask("issueText", { number: known.issue.number }).then(toClaude))
$("issue-comment").onclick = () => { const { number } = known.issue; write({ title: `Comment on ${number}`, hint: "Your comment", actions: [["Comment", text => ask("issueComment", { number, text }), true]] }) }

// Branches

let branches = null
const tellResult = result => { if (result?.note) note(result.note, /^(Nothing|Up to date)/.test(result.note) ? "info" : "done"); else if (result?.title) question(result.title, result.text) }
/// Everything that changes the repository, one after another.
const git = (action, values = {}) => work(async () => {
  tellResult(await ask(action, values))
  if ($("branches").open) loadBranches()
})
async function gitAfter(title, text, button, action, values) {
  const running = branches?.isRunning ? "\n\nA command is still running in a terminal of this folder." : ""
  if (await question(title, text + running, button)) git(action, values)
}

$("branch").onclick = () => {
  branches = null
  $("find-branch").value = ""
  $("branch-list").replaceChildren()
  $("branches-head").textContent = project.branch
  showActions()
  $("branches").showModal()
  $("branches-end").focus()
  loadBranches()
}
$("branches-end").onclick = () => $("branches").close()
$("branches").onclick = event => { if (event.target === $("branches")) $("branches").close() }

async function loadBranches() {
  try { branches = await ask("branches") } catch (error) { return note(error.message, "error") }
  showActions()
  showBranches()
}

function showActions() {
  const operation = branches?.operation
  $("branches-head").textContent = branches?.head ?? project.branch
  $("stopped").hidden = !operation
  $("git-actions").hidden = !!operation
  if (operation) {
    $("stopped").querySelector("p").textContent = `${operation.noun} waits for you. Resolve the conflicts in Changes first.`
    $("continue").onclick = () => git("continue", { operation: operation.id })
    $("abort").onclick = () => gitAfter(`Abort the ${operation.noun.toLowerCase()}?`, "The branch goes back to where it was before. What was resolved or changed since then is lost.", "Abort", "abort", { operation: operation.id })
  }
  const actions = [[project.news ? `Pull ↓${project.news}` : "Pull", pull], ["Push", () => work(push)], ["Fetch", () => git("fetch")], ["New branch", () => newBranch()], ["Stash", stash], ["Stashes", showStashes]]
  $("git-actions").replaceChildren(...actions.map(([title, act]) => press(title, "", act)))
}

function showBranches() {
  if (!branches) return
  const text = $("find-branch").value.trim().toLowerCase(), found = branches.branches.filter(one => one.name.toLowerCase().includes(text))
  const rows = [["Local", found.filter(one => !one.isRemote)], ["Remote", found.filter(one => one.isRemote)]].flatMap(([title, some]) => some.length ? [make("li", "group", title), ...some.slice(0, 200).map(branchRow)] : [])
  $("branch-list").replaceChildren(...rows, ...(rows.length ? [] : [make("li", "empty", "No such branch")]))
}
$("find-branch").oninput = showBranches

function branchRow(one) {
  const row = line(one.name, ago(one.date), one.new ? `↓${one.new}` : null, () => one.isCurrent ? choose([["Rename", () => rename(one)], ["New branch from here", () => newBranch(one)]]) : chooseBranch(one), icon("branch"))
  row.className = one.isCurrent ? "names-first shown" : "names-first"
  if (one.isCurrent) row.querySelector("button").append(make("b", "tick", "✓"))
  return row
}

function chooseBranch(one) {
  const { current, operation } = branches, values = { reference: one.reference }, choices = []
  if (!operation) {
    if (!one.hasLocal) choices.push(["Switch to it", () => branches.isRunning ? gitAfter(`Switch to “${one.name}”?`, "Switching changes the files.", "Switch", "switch", values) : git("switch", values)])
    if (current) {
      choices.push([`Merge into ${current}`, () => gitAfter(`Merge “${one.name}” into “${current}”?`, "", "Merge", "merge", { ...values, current })],
        [`Rebase ${current} onto it`, () => gitAfter(`Rebase “${current}” onto “${one.name}”?`, "Your commits are put on top of it and get new numbers.", "Rebase", "rebase", { ...values, current })])
    }
    choices.push(["New branch from here", () => newBranch(one)])
  }
  if (!one.isRemote) choices.push(["Rename", () => rename(one)], ["Delete", () => gitAfter(`Delete “${one.name}”?`, "Only here: a branch of this name on the remote stays.", "Delete", "deleteBranch", values)])
  choose([[one.name], ...choices])
}

const done = async (action, values) => { tellResult(await ask(action, values)); if ($("branches").open) loadBranches() }
function newBranch(from = null, text = "") {
  write({ title: `New branch from ${from?.name ?? project.branch}`, detail: "It becomes the current branch.", text, hint: "Name", isLong: false, actions: [["Create", name => done("newBranch", { name, ...(from ? { reference: from.reference } : {}) }), true]] })
}
const rename = one => write({ title: `Rename “${one.name}”`, detail: "Only here: a branch of this name on the remote keeps it.", text: one.name, hint: "Name", isLong: false, actions: [["Rename", name => done("rename", { name, reference: one.reference }), true]] })
const stash = () => write({ title: "Stash all changes?", detail: "They are put aside, and the files go back to the latest commit. Stashes brings them back.", hint: "Message, if you like", box: "Also new files that git does not know", isLong: false, mayBeEmpty: true, actions: [["Stash", (message, withNew) => done("stash", { message, withNew }), true]] })

const pull = () => work(async () => {
  const plan = await ask("pull")
  if (!plan.from) { tellResult(plan); return loadBranches() }
  const text = `${count(plan.behind, "commit")} there, ${count(plan.ahead, "commit")} of yours here. Merge joins them with a commit of its own. Rebase puts yours on top of theirs.`
  const ways = [["Merge", () => git("pull", { how: "merge" }), "Joins both with a commit of its own"], ["Rebase", () => git("pull", { how: "rebase" }), "Puts your commits on top of theirs"]]
  choose([[`${plan.branch} and ${plan.from} both have new commits: ${text.split(". ")[0]}.`], ...(plan.prefersRebase ? ways.reverse() : ways)])
})

async function showStashes() {
  let found
  try { found = await ask("stashes") } catch (error) { return note(error.message, "error") }
  if (!found.length) return note("No stashes")
  choose([["Stashes"], ...found.map(one => [one.message, () => choose([[one.message], ["Apply", () => git("applyStash", { commit: one.commit })], ["Apply and delete", () => git("applyStash", { commit: one.commit, drops: true })]]), ago(one.date)])])
}

// The icons of files, as on the Mac

const iconNumbers = new Map(), iconDrawings = new Map()
let missingIcons = new Map()

function fileIcon(path, isFolder = false, isOpen = false) {
  const picture = make("img", "icon type"), key = isFolder ? `${path}/` : path
  picture.alt = ""
  picture.decoding = "sync"
  picture.dataset.key = key
  picture.isOpen = isOpen
  if (iconNumbers.has(key)) paintIcon(picture)
  else {
    if (!missingIcons.size) queueMicrotask(loadIcons)
    missingIcons.set(key, [...missingIcons.get(key) ?? [], picture])
  }
  return picture
}

function paintIcon(picture) {
  const drawing = iconDrawings.get(iconNumbers.get(picture.dataset.key) + (picture.isOpen ? 1 : 0))
  if (drawing) picture.src = `data:image/svg+xml;base64,${drawing}`
}

async function loadIcons() {
  const asked = missingIcons, keys = [...asked.keys()]
  missingIcons = new Map()
  for (let start = 0; start < keys.length; start += 400) {
    const some = keys.slice(start, start + 400), folders = some.filter(key => key.endsWith("/")), files = some.filter(key => !key.endsWith("/"))
    let found
    try { found = await ask("icons", { files, folders: folders.map(key => key.slice(0, -1)), known: [...iconDrawings.keys()] }) } catch { return }
    for (const [number, drawing] of Object.entries(found.drawings)) iconDrawings.set(Number(number), drawing)
    files.forEach((key, index) => iconNumbers.set(key, found.files[index]))
    folders.forEach((key, index) => iconNumbers.set(key, found.folders[index]))
    for (const key of some) asked.get(key).forEach(paintIcon)
  }
}

// Swiping to the right goes back

/// What can be scrolled that way itself keeps the swipe.
function scrollsLeft(element) {
  for (; element && element.id !== "project"; element = element.parentElement) if (element.scrollLeft > 0 && /auto|scroll/.test(getComputedStyle(element).overflowX)) return true
  return element === null
}

let swipe = null
$("project").addEventListener("touchstart", event => {
  swipe = null
  const section = event.target.closest("#project > section"), isTurned = isFull && innerHeight > innerWidth
  const button = isFull ? section?.querySelector(".full-screen") : [...section?.querySelectorAll(".back") ?? []].find(one => one.offsetParent)
  if (event.touches.length > 1 || !button || isWide.matches && !isFull || event.target.closest("#screen, input, textarea") || scrollsLeft(event.target)) return
  swipe = { section, button, isTurned, x: event.touches[0].clientX, y: event.touches[0].clientY, at: Date.now(), along: 0, isOn: false }
}, { passive: true })

$("project").addEventListener("touchmove", event => {
  if (!swipe) return
  const x = event.touches[0].clientX - swipe.x, y = event.touches[0].clientY - swipe.y, along = swipe.isTurned ? y : x, across = Math.abs(swipe.isTurned ? x : y)
  if (!swipe.isOn) {
    if (across < 10 && Math.abs(along) < 10) return
    if (along < across * 1.5 || event.touches.length > 1 || !getSelection().isCollapsed) return void (swipe = null)
    swipe.isOn = true
  }
  if (event.cancelable) event.preventDefault()
  swipe.along = Math.max(0, along)
  if (!isFull) swipe.section.style.transform = `translateX(${swipe.along}px)`
}, { passive: false })

function endSwipe(event) {
  const { section, button, along, at, isOn, isTurned } = swipe ?? {}
  swipe = null
  if (!isOn) return
  section.style.transform = ""
  if (event.type === "touchend" && (along > (isTurned ? innerHeight : innerWidth) * .3 || along > 50 && along / (Date.now() - at) > .4)) button.click()
}
$("project").addEventListener("touchend", endSwipe)
$("project").addEventListener("touchcancel", endSwipe)

// Code on the whole screen, sideways

let isFull = false, firstRow = null
const fullViews = ["file", "diff"]

function paintFull() {
  if (fullViews.every(name => $(name).hidden)) isFull = false
  for (const name of fullViews) {
    const button = $(name).querySelector(".full-screen")
    $(name).classList.toggle("full", isFull && !$(name).hidden)
    button.setAttribute("aria-pressed", isFull)
    button.setAttribute("aria-label", isFull ? "Leave full screen" : "Full screen")
    button.querySelector("use").setAttribute("href", isFull ? "#i-small" : "#i-full")
  }
  if (!isFull && document.fullscreenElement) document.exitFullscreen().catch(() => {})
}

/// The lines break elsewhere then, so the first one that is seen is found again.
function rememberRow(name) {
  const box = $(`${name}-scroll`), rows = [...$(`${name}-rows`).children], start = rows[0]?.offsetTop
  const row = rows.find(one => one.offsetTop - start + one.offsetHeight > box.scrollTop)
  firstRow = row && box.scrollTop > 0 ? { box, row, start: rows[0], until: Date.now() + 1500 } : null
}
function returnToRow() {
  if (firstRow && Date.now() < firstRow.until) firstRow.box.scrollTop = firstRow.row.offsetTop - firstRow.start.offsetTop
}
addEventListener("resize", returnToRow)

async function setFull(name, next) {
  rememberRow(name)
  isFull = next
  paintFull()
  returnToRow()
  // An iPhone lets no page turn the screen: the styles turn the page there.
  if (!isFull || isApple || !isTouch.matches || !document.documentElement.requestFullscreen) return
  try {
    await document.documentElement.requestFullscreen()
    await window.screen.orientation.lock("landscape")
  } catch {}
}
for (const name of fullViews) $(name).querySelector(".full-screen").onclick = () => setFull(name, !isFull)
document.addEventListener("fullscreenchange", () => { if (!document.fullscreenElement && isFull) { isFull = false; paintFull() } })
addEventListener("keydown", event => { if (event.key === "Escape" && isFull && !document.querySelector("dialog[open]")) { isFull = false; paintFull() } })

// The projects, in the groups they have on the Mac

let projects = null, projectTimer = 0
/// Closed here: the Mac keeps its own.
const closedGroups = new Set(JSON.parse(localStorage.getItem("closedGroups") ?? "[]"))

async function loadProjects() {
  clearTimeout(projectTimer)
  if (path || $("projects").hidden) return
  try { projects = await ask("projects") } catch {}
  paintProjects()
  loadUsage()
  projectTimer = setTimeout(loadProjects, 3000)
}

let usageAsked = 0
/// How much of each plan is used. The Mac asks Claude Code again after some minutes.
async function loadUsage() {
  const asks = Date.now() - usageAsked > 300000
  try {
    if (asks) { usageAsked = Date.now(); paintUsage(await ask("usage")) }
    paintUsage(await ask("usage", { asks }))
  } catch {}
}
function paintUsage(all) {
  const box = $("plan-usage"), key = JSON.stringify(all)
  if (box.shown === key) return
  box.shown = key
  box.hidden = !all.length
  box.replaceChildren(make("p", "group", "Plan usage"), ...all.map(one => {
    const row = make("div", "plan"), who = make("div")
    who.append(make("strong", "", one.name), make("span", "", one.login))
    row.append(who, usageOf(one.usage.filter(limit => !limit.scope)))
    return row
  }))
}

let isPressing = false
for (const [name, value] of [["pointerdown", true], ["pointerup", false], ["pointercancel", false]]) addEventListener(name, () => { isPressing = value }, true)

function paintProjects() {
  // A tap could hit a row that is just being replaced.
  if (isPressing) return
  for (const [list, field] of [["project-list", "find-project"], ["switch-list", "find-switch"]]) {
    const typed = $(field).value.trim().toLowerCase(), state = JSON.stringify([projects, typed, [...closedGroups], path, Math.floor(Date.now() / 60000)])
    if (!projects || !$(list).offsetParent || $(list).shownState === state) continue
    $(list).shownState = state
    $(list).replaceChildren(...(typed ? foundProjects(typed) : groupedProjects()))
  }
}

const allProjects = () => [...projects.open.map(one => ({ ...one, isOpen: true })), ...projects.recent]

function groupedProjects() {
  const all = allProjects(), open = all.filter(one => one.isOpen), rest = all.filter(one => !one.isOpen && !one.group)
  const groups = projects.groups.flatMap(name => {
    const inner = all.filter(one => one.group === name), isClosed = closedGroups.has(name)
    return inner.length ? [groupRow(name, inner.length, isClosed), ...(isClosed ? [] : inner.map(one => projectRow(one, "inner")))] : []
  })
  const part = (title, rows, number = rows.length) => {
    if (!rows.length) return []
    const head = make("li", "group", title)
    head.append(make("span", "", String(number)))
    return [head, ...rows]
  }
  const rows = [["Needs you", "asks"], ["Working", "works"], ["Quiet", "done", "quiet"]].flatMap(([title, ...which]) => part(title, open.filter(one => which.includes(one.status.is)).map(one => projectRow(one))))
  rows.push(...part("Groups", groups, projects.groups.length), ...part("Recent", rest.map(one => projectRow(one))))
  return rows.length ? rows : [make("li", "empty", "Open a project on the Mac first.")]
}

function foundProjects(typed) {
  const words = typed.split(/\s+/), rank = one => { const at = one.name.toLowerCase().indexOf(words[0]); return at < 0 ? 2 : Math.min(at, 1) }
  const found = allProjects().filter(one => words.every(word => `${one.name}\n${one.group ?? ""}\n${one.place}`.toLowerCase().includes(word)))
  return found.length ? found.sort((a, b) => rank(a) - rank(b)).map(one => projectRow(one, "", true)) : [make("li", "empty", "No such project or group")]
}

function projectRow(one, look = "", isFound = false) {
  const isHere = one.path === path, go = () => isHere ? $("switcher").close() : one.isOpen ? enter(one.path) : attempt(ask("open", { path: one.path }).then(() => enter(one.path)))
  const { is, text, since } = one.isOpen && !isLongAgo(one.status) ? one.status : quiet, isOn = is === "asks" || is === "works"
  const row = line(one.name, [isFound && one.group, one.isOpen ? one.branch : one.place].filter(Boolean).join(", "), is === "works" && since && ago(since) !== "now" ? ago(since) : is === "done" ? `Done ${ago(since)}` : one.changes ? `${one.changes} changed` : "", go, one.isOpen ? sign(is) : icon("folder"))
  row.className = `names-first ${look} ${isHere ? "shown" : ""} ${isOn ? is : ""}`
  if (isOn) row.querySelector(".what").append(make("em", "", text))
  row.append(dots(one.name, () => groupChoices(one)))
  return row
}

function groupRow(name, number, isClosed) {
  const row = line(name, "", String(number), () => {
    if (!closedGroups.delete(name)) closedGroups.add(name)
    localStorage.setItem("closedGroups", JSON.stringify([...closedGroups]))
    paintProjects()
  }, icon("folder", "folder"))
  row.querySelector("button").prepend(make("i", isClosed ? "closed" : "open"))
  row.querySelector("button").setAttribute("aria-expanded", !isClosed)
  row.append(dots(name, () => choose([[name], ["Rename", () => write({ title: `Rename “${name}”`, detail: "Also on the Mac.", text: name, hint: "Name of the group", isLong: false, actions: [["Rename", to => regroup("renameGroup", { group: name, to }), true]] })],
    ["Ungroup", () => attempt(regroup("renameGroup", { group: name, to: null })), "The projects stay"]])))
  return row
}

function dots(name, work, about = "Group of") {
  const button = press("", "dots", work)
  button.setAttribute("aria-label", `${about} ${name}`)
  button.setAttribute("aria-haspopup", "dialog")
  button.append(icon("more"))
  return button
}

function groupChoices(one) {
  const move = group => regroup("group", { path: one.path, group })
  choose([[one.name], ...projects.groups.filter(name => name !== one.group).map(name => [`Move to “${name}”`, () => attempt(move(name))]),
    ["New group", () => write({ title: "New group", detail: `With “${one.name}” in it. The Mac shows it as well.`, hint: "Name, such as Work", isLong: false, actions: [["Create", move, true]] })],
    ...(one.group ? [[`Take out of “${one.group}”`, () => attempt(move(null))]] : [])])
}

async function regroup(action, values) {
  projects = await ask(action, values)
  paintProjects()
}

for (const id of ["find-project", "find-switch"]) {
  $(id).oninput = paintProjects
  $(id).onkeydown = event => { if (event.key === "Enter" && !event.isComposing && $(id).value.trim()) $(id).parentElement.querySelector(".list li > button")?.click() }
}

$("switch").onclick = async () => {
  try { projects = await ask("projects") } catch (error) { return note(error.message, "error") }
  $("find-switch").value = ""
  $("switcher").showModal()
  if (matchMedia("(hover: hover)").matches) $("find-switch").focus()
  paintProjects()
}
$("switcher-end").onclick = () => $("switcher").close()
$("switcher").onclick = event => { if (event.target === $("switcher")) $("switcher").close() }
$("leave").onclick = () => { $("switcher").close(); showProjects() }

enable()
boot()
navigator.serviceWorker?.register("/worker.js").catch(() => {})
