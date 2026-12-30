(() => {
  window.vibediff = true;
  const root = document.documentElement;
  const $ = (q, el = document) => el.querySelector(q);
  const $$ = (q, el = document) => [...el.querySelectorAll(q)];
  const wide = matchMedia("(min-width: 1000px)");
  const moves = root.classList.contains("anim");
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
  const again = (el, name) => { el.classList.remove(name); void el.offsetWidth; el.classList.add(name); };

  const code = $("#code"), files = $$(".file"), ids = files.map((file) => file.id);
  const rows = $$(".files li"), boxes = rows.map((row) => $("input", row)), all = $("#all");
  const strip = $(".ft"), fileTabs = $$("a", strip), tabBar = $(".tabs"), tabs = $$("a[data-for]", tabBar);
  const chat = $("#chat"), term = $("#term"), ask = $("#ask"), form = $("#say"), input = $("#input"), ghost = $("#ghost"), chips = $("#chips");
  const next = $("#next"), asksButton = $("#asks"), acct = $("#acct"), diff = $("#diff");
  const count = $("#count"), badge = $("#badge");
  const pops = $("#pops"), pieces = $$(".piece", pops);
  const download = $("[data-dl]").href, first = term.innerHTML, firstChips = chips.innerHTML;
  let current = -1, told = new Set([0]), token = 0, playing = false, allRead = false, dwell = 0;

  // Which file is on screen

  function slide(bar, el) {
    const ind = $(".ind", bar);
    if (!el || !el.offsetWidth) { ind.style.opacity = 0; return; }
    ind.style.width = el.offsetWidth + "px";
    ind.style.transform = `translateX(${el.offsetLeft}px)`;
    ind.style.opacity = 1;
  }

  function place() {
    slide(strip, fileTabs[current]);
    slide(tabBar, tabs.find((tab) => tab.classList.contains("on")));
    $$(".wtabs").forEach((bar) => slide(bar, $(".on", bar)));
  }

  function show(i) {
    if (i === current || i < 0) return;
    current = i;
    rows.forEach((row, k) => row.classList.toggle("on", k === i));
    fileTabs.forEach((tab, k) => tab.classList.toggle("on", k === i));
    tabs.forEach((tab) => tab.classList.toggle("on", tab.dataset.for.split(" ").includes(ids[i])));
    place();
    $("#pos").textContent = `${i + 1}/${ids.length}`;
    strip.scrollTo({ left: fileTabs[i].offsetLeft - (strip.clientWidth - fileTabs[i].offsetWidth) / 2 });
    const last = i === ids.length - 1;
    next.href = last ? download : "#" + ids[i + 1];
    next.toggleAttribute("data-dl", last);
    $("span", next).textContent = last ? "Download for macOS" : "Next file";
    $("code", next).textContent = last ? "" : ids[i + 1] + ".md";
    again(next, "swap");
    clearTimeout(dwell);
    dwell = setTimeout(() => {
      if (playing) return;
      read(i);
      if (wide.matches) tell(i);
    }, 650);
  }

  function go(id) {
    document.getElementById(id).scrollIntoView({ behavior: moves ? "smooth" : "auto", block: "start" });
    history.replaceState(null, "", "#" + id);
  }

  // What was read

  function tally() {
    const n = boxes.filter((box) => box.checked).length;
    all.checked = n === boxes.length;
    all.indeterminate = n > 0 && n < boxes.length;
    $("#readn").textContent = `${n} of ${boxes.length} read`;
    if (n < boxes.length || allRead) return;
    allRead = true;
    line("m sys").textContent = `All ${n} read. Your turn.`;
    asking(true);
    again($("[data-dl]", $(".commit")), "pulse");
  }

  function read(i) {
    if (boxes[i].checked) return;
    boxes[i].checked = true;
    tally();
  }

  boxes.forEach((box) => box.addEventListener("change", tally));
  all.addEventListener("change", () => {
    boxes.forEach((box) => { box.checked = all.checked; });
    tally();
  });

  // The chat

  const stick = () => { term.scrollTop = term.scrollHeight; };

  function line(kind) {
    const p = document.createElement("p"), words = document.createElement("span");
    const mark = document.createElement(kind === "you" ? "span" : "i");
    p.className = kind;
    mark.textContent = kind === "you" ? ">" : "\u23FA";
    if (kind !== "you") mark.className = "dot";
    p.append(mark, " ", words);
    term.append(p);
    stick();
    return words;
  }

  async function fill(words, text, pace, my, byLetter) {
    if (moves && my === token) {
      const parts = byLetter ? [...text] : text.match(/\S+\s*/g);
      let shown = "";
      words.classList.add("caret");
      for (const part of parts) {
        if (my !== token) break;
        shown += part;
        words.textContent = shown;
        stick();
        await sleep(pace);
      }
      words.classList.remove("caret");
    }
    words.textContent = text;
    stick();
  }

  function forget(id) {
    $$(`a[href="#${id}"]`, chips).forEach((chip) => chip.classList.add("gone"));
    if (!ask.hidden || !$("a:not(.gone)", chips)) chips.hidden = true;
  }

  async function tell(i) {
    if (told.has(i)) return;
    told.add(i);
    const file = files[i], my = ++token;
    forget(file.id);
    const question = line("you"), answer = line("m");
    answer.parentNode.hidden = true;
    await fill(question, file.dataset.ask, 26, my, true);
    answer.parentNode.hidden = false;
    await fill(answer, file.dataset.answer, 24, my);
  }

  function asking(on) {
    ask.hidden = !on;
    form.hidden = on;
    asksButton.hidden = !on;
    chips.hidden = on || !$("a:not(.gone)", chips);
    if (on && moves) again(ask, "rise");
    stick();
  }

  $("#later").addEventListener("click", () => asking(false));
  asksButton.addEventListener("click", () => {
    asking(true);
    $(".opt", ask).focus({ preventScroll: true });
    if (!wide.matches) chat.scrollIntoView({ behavior: moves ? "smooth" : "auto", block: "start" });
  });
  ask.addEventListener("keydown", (e) => {
    const options = $$(".opt", ask), step = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (/^[1-3]$/.test(e.key)) { e.preventDefault(); options[e.key - 1].click(); }
    if (step) { e.preventDefault(); options[(options.indexOf(document.activeElement) + step + options.length) % options.length].focus(); }
  });

  const topics = [
    ["light", /light|\bram\b|memory|\bmb\b|small|fast|heavy/],
    ["accounts", /account|login|log in|personal|codex|usage|limit/],
    ["pull-requests", /pull|\bprs?\b|review|github|gitlab|bitbucket|merge|approve/],
    ["phone", /phone|mobile|remote|iphone|android|tailscale|cloudflare/],
    ["install", /install|download|build|notariz|open it|get it/],
    ["read", /what|this|read|change|diff|hello|^hi\b|help|\?/],
  ];

  form.addEventListener("submit", (e) => {
    e.preventDefault();
    const said = input.value.trim(), low = said.toLowerCase();
    if (!said) return;
    input.value = "";
    if (/^\/?(clear|new)$/.test(low)) return replay();
    const my = ++token, hit = topics.find(([, words]) => words.test(low));
    line("you").textContent = said;
    const answer = line("m");
    if (!hit) return fill(answer, "This chat only knows VibeDiff. Try: how light? accounts? pull requests? from my phone? install", 24, my);
    const i = ids.indexOf(hit[0]);
    told.add(i);
    forget(ids[i]);
    fill(answer, files[i].dataset.answer, 24, my);
    go(ids[i]);
  });

  async function put(text) {
    asking(false);
    if (!wide.matches) chat.scrollIntoView({ behavior: moves ? "smooth" : "auto", block: "start" });
    const my = ++token;
    input.value = "";
    if (moves) for (let i = 3; i < text.length; i += 3) {
      if (my !== token) break;
      input.value = text.slice(0, i);
      await sleep(12);
    }
    input.value = text;
    input.focus({ preventScroll: true });
    input.scrollLeft = input.scrollWidth;
  }

  function flash(button, text) {
    const label = $("span", button) || button, was = label.textContent;
    label.textContent = text;
    button.classList.add("did");
    setTimeout(() => { label.textContent = was; button.classList.remove("did"); naming(); }, 1600);
  }

  $("#askbtn").addEventListener("click", () => put(`@tour/${ids[Math.max(0, current)]}.md `));
  $$(".send").forEach((button) => button.addEventListener("click", () => {
    put(button.dataset.say);
    flash(button, "In the chat");
  }));

  // The underlined words of the headline: the note below them says which agents

  const agents = $(".ai"), note = $("#agents");
  let kept = false;
  const shown = (on) => note.classList.toggle("open", on || kept);
  const keep = (on) => { kept = on; agents.setAttribute("aria-expanded", on); shown(on); };
  agents.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse") shown(true); });
  agents.addEventListener("pointerleave", () => shown(false));
  agents.addEventListener("focus", () => { if (agents.matches(":focus-visible")) shown(true); });
  agents.addEventListener("blur", () => keep(false));
  agents.addEventListener("click", () => keep(!kept));

  // The buttons of the page

  document.addEventListener("click", (e) => {
    const ver = $(".ver");
    if (ver.open && !ver.contains(e.target)) ver.open = false;
    if (kept && !agents.contains(e.target)) keep(false);
    const wanted = e.target.closest("[data-dl]");
    if (wanted && sheet.showModal && !e.metaKey && !e.ctrlKey && !e.shiftKey) { e.preventDefault(); warn(wanted); }
  });

  // Before a download: what macOS will say. The button in it is the link that was clicked.

  const sheet = $("#warn"), sheetGo = $("#warn-go");
  const toInstall = () => { asking(false); go("install"); };

  function warn(link) {
    sheetGo.href = link.href;
    sheet.classList.remove("out");
    if (!sheet.open) sheet.showModal();
  }

  function unwarn(then) {
    if (!sheet.open || sheet.classList.contains("out")) return;
    sheet.classList.add("out");
    setTimeout(() => {
      sheet.close();
      sheet.classList.remove("out");
      if (then) then();
    }, moves ? 160 : 0);
  }

  sheet.addEventListener("cancel", (e) => { e.preventDefault(); unwarn(); });
  sheet.addEventListener("click", (e) => { if (e.target === sheet) unwarn(); });
  $("#warn-no").addEventListener("click", () => unwarn());
  sheetGo.addEventListener("click", () => unwarn(toInstall));
  $("#warn-build").addEventListener("click", (e) => { e.preventDefault(); unwarn(toInstall); });

  document.addEventListener("keydown", (e) => {
    if (e.key !== "Escape" || sheet.open) return;
    if (note.classList.contains("open")) return keep(false);
    if (pops.classList.contains("one")) return putBack(null);
    if ($(".ver").open) { $(".ver").open = false; return; }
    if (!ask.hidden) { asking(false); if (wide.matches) input.focus({ preventScroll: true }); }
  });

  $$(".modes button").forEach((button) => button.addEventListener("click", () => {
    $$(".modes button").forEach((other) => {
      other.classList.toggle("on", other === button);
      other.setAttribute("aria-pressed", other === button);
    });
    $$(".rows", diff).forEach((part) => { part.hidden = !part.classList.contains(button.dataset.mode); });
    again(diff, "swap");
  }));
  $$(".fold", diff).forEach((fold) => fold.addEventListener("click", () => diff.classList.add("open")));

  // The accounts: the one in use names its tool on the buttons, and its usage stands beside the chat

  const accounts = $("#accts");
  const level = (el) => el.className.replace("lim", "").trim();
  let tool = "Claude";

  function naming() {
    $$("[data-t]").forEach((el) => { el.textContent = el.dataset.t.replace("%", tool); });
  }

  function pick(radio) {
    $$(".acard", accounts).forEach((card) => card.classList.toggle("on", $("input", card) === radio));
    const limits = $$(".lim", radio.parentNode).slice(0, 2), pressing = limits.find(level) || limits[0], number = $("b", acct);
    $(".av", acct).textContent = radio.dataset.letter;
    $("span", acct).textContent = radio.value;
    $$("u", acct).forEach((bar, k) => {
      bar.hidden = !limits[k];
      if (!limits[k]) return;
      bar.className = level(limits[k]);
      bar.style.setProperty("--p", limits[k].style.getPropertyValue("--p"));
    });
    number.textContent = pressing ? $("b", pressing).textContent : "";
    number.className = pressing ? level(pressing) : "";
    again(acct, "flip");
    if (tool === radio.dataset.tool) return;
    tool = radio.dataset.tool;
    naming();
    $$("[data-t]").forEach((el) => again(el, "renamed"));
  }

  accounts.addEventListener("change", (e) => pick(e.target));
  $("#addacct").addEventListener("click", (e) => {
    const card = $(".acard", accounts).cloneNode(true), radio = $("input", card);
    Object.assign(radio, { value: "Client", checked: true });
    Object.assign(radio.dataset, { letter: "C", tool: "Claude" });
    radio.setAttribute("aria-label", "Client, Claude Code");
    $(".av", card).textContent = "C";
    $(".who b", card).firstChild.textContent = "Client";
    $(".who span", card).textContent = "mai@client.example";
    $(".lims", card).remove();
    card.classList.add("new");
    e.currentTarget.before(card);
    e.currentTarget.hidden = true;
    pick(radio);
  });
  // A browser may bring back the choice of the last visit
  if (!$("input", accounts).checked) pick($("input:checked", accounts));

  // The pull request: its tabs

  function turn(bar, name) {
    $$("button", bar).forEach((tab) => {
      tab.classList.toggle("on", tab.dataset.page === name);
      tab.setAttribute("aria-pressed", tab.dataset.page === name);
    });
    $$(".wpage", bar.closest(".wbox")).forEach((page) => {
      page.hidden = page.dataset.page !== name;
      if (!page.hidden) again(page, "swap");
    });
    slide(bar, $(".on", bar));
  }

  $$(".wtabs").forEach((bar) => bar.addEventListener("click", (e) => {
    const tab = e.target.closest("button");
    if (tab) turn(bar, tab.dataset.page);
  }));

  // Its files, what was said about a line, a review and the merge

  const pr = $("#pr"), fdiff = $(".fdiff", pr), me = $("#me"), merge = $("#merge");
  const cart = $('.rows[data-file="cart"] .w', fdiff);
  let verdict = "";

  // The changes of cart.ts are those of the first file, with nothing folded
  $$("#diff .rows.uni .ln").forEach((line) => {
    const copy = line.cloneNode(true);
    copy.classList.remove("hid");
    cart.append(copy);
  });

  function openFile(key) {
    const row = $(`.flist .frow[data-file="${key}"]`, pr), path = $(".fpath", fdiff);
    turn($(".wtabs", pr), "files");
    $$(".flist .frow", pr).forEach((other) => other.classList.toggle("on", other === row));
    $$(".rows", fdiff).forEach((rows) => { rows.hidden = rows.dataset.file !== key; });
    $(".path", path).replaceChildren($("span", row).textContent, Object.assign(document.createElement("b"), { textContent: $("b", row).textContent }));
    $(".cnt", path).replaceWith($(".cnt", row).cloneNode(true));
    again(fdiff, "swap");
  }

  $$(".frow", pr).forEach((row) => row.addEventListener("click", () => openFile(row.dataset.file)));
  $("#ffind").addEventListener("input", (e) => {
    const wanted = e.target.value.trim().toLowerCase();
    $$(".flist .frow", pr).forEach((row) => { row.hidden = !row.textContent.toLowerCase().includes(wanted); });
  });

  const noted = $$(".ln", cart).find((line) => $$("u", line)[1].textContent === "15");
  const pin = Object.assign(document.createElement("button"), { type: "button", className: "pin" });
  pin.setAttribute("aria-label", "What was said about this line");
  pin.setAttribute("aria-expanded", "false");
  noted.prepend(pin);
  pin.addEventListener("click", () => {
    const open = noted.nextElementSibling.classList.contains("inl");
    if (open) noted.nextElementSibling.remove();
    else noted.after(Object.assign($(".talk", pr).cloneNode(true), { className: "talk inl" }));
    pin.setAttribute("aria-expanded", !open);
  });

  $("#fold-thread").addEventListener("click", (e) => e.currentTarget.setAttribute("aria-expanded", !$("#thread").classList.toggle("shut")));
  $("#resolve").addEventListener("click", (e) => {
    const done = $("#thread").classList.toggle("done");
    $("#resolved").hidden = !done;
    e.currentTarget.textContent = done ? "Open again" : "Resolve";
  });

  // With an approval the rules of main are met
  function review(kind) {
    verdict = verdict === kind ? "" : kind;
    const mark = document.createElement(verdict ? "i" : "em");
    mark.className = "st " + ({ yes: "yes", no: "nay" }[verdict] || "");
    if (!verdict) mark.textContent = "waiting";
    me.lastElementChild.replaceWith(mark);
    again(mark, "bump");
    $("#approve").classList.toggle("did", verdict === "yes");
    $("#approve").textContent = verdict === "yes" ? "Approved" : "Approve";
    $("#changes").textContent = verdict === "no" ? "Changes requested" : "Request changes";
    $("#rules").hidden = verdict === "yes";
    merge.disabled = verdict !== "yes";
  }

  $("#approve").addEventListener("click", () => review("yes"));
  $("#changes").addEventListener("click", () => review("no"));
  merge.addEventListener("click", () => {
    const state = $("#pr-state");
    Object.assign(merge, { disabled: true, textContent: "Merged" }).classList.add("did");
    $("#approve").disabled = $("#changes").disabled = true;
    state.classList.add("merged");
    $("span", state).textContent = "Merged";
    again(state, "renamed");
  });

  function comments(form, list) {
    form.addEventListener("submit", (e) => {
      e.preventDefault();
      const input = $("input", form), text = input.value.trim();
      if (!text) return;
      const card = document.createElement("div"), by = document.createElement("p"), words = document.createElement("p");
      input.value = "";
      card.className = "said new";
      by.className = "by";
      by.append($(".face", me).cloneNode(true), Object.assign(document.createElement("b"), { textContent: "linh" }), Object.assign(document.createElement("span"), { textContent: "now" }));
      words.textContent = text;
      card.append(by, words);
      list.append(card);
    });
  }

  comments($("#pr-say"), $("#pr-said"));

  $("#copy").addEventListener("click", async (e) => {
    const button = e.currentTarget, lines = $("#build");
    try {
      await navigator.clipboard.writeText(lines.textContent);
    } catch {
      const range = document.createRange();
      range.selectNodeContents(lines);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    }
    flash(button, "Copied");
  });

  // How light it is: 8 GB as squares of 1 MB, with those lit that VibeDiff takes

  const mem = $("#mem"), field = $("#field"), figs = $$(".fig", mem), TOTAL = 8192;
  const pen = $("canvas", field).getContext("2d"), empty = document.createElement("canvas");
  const grid = { pitch: 0, cols: 0, spots: [] };
  let taken = $(".fig.on", mem), full = false, lit = 0, drawing = 0, tour = 0;

  // One use of VibeDiff is a block: the squares go down first, in strips that are as high as a block
  function order() {
    const { cols } = grid, lines = Math.ceil(TOTAL / cols), high = Math.round(Math.sqrt(taken.dataset.n * 0.75));
    grid.spots = [];
    for (let top = 0; top < lines; top += high) for (let x = 0; x < cols; x += 1) for (let y = top; y < Math.min(top + high, lines); y += 1) {
      if (y * cols + x < TOTAL) grid.spots.push([x, y]);
    }
  }

  const square = (pitch) => Math.min(pitch - 1, Math.round(pitch * 0.76));

  function paint() {
    const { pitch, spots } = grid, size = square(pitch), n = +taken.dataset.n;
    pen.clearRect(0, 0, empty.width, empty.height);
    pen.drawImage(empty, 0, 0);
    for (let k = 0; k < lit; k += 1) {
      pen.fillStyle = full && k > lit - 90 && lit < fits() * n ? "#fff" : Math.floor(k / n) % 2 ? "#a3386b" : "#ff8abb";
      pen.fillRect(spots[k][0] * pitch, spots[k][1] * pitch, size, size);
    }
  }

  const fits = () => Math.floor(TOTAL / taken.dataset.n);

  // Whole pixels for every square, or they would shimmer: so the number in a row follows the width
  function layField() {
    const dots = devicePixelRatio || 1, width = Math.floor(field.clientWidth * dots), canvas = pen.canvas;
    if (!width) return;
    const ideal = Math.max(width / 160, 3.5 * dots);
    let best = null;
    for (let pitch = Math.max(2, Math.ceil(ideal * 0.85)); pitch <= Math.round(ideal * 1.1); pitch += 1) for (let less = 0; less < 5; less += 1) {
      const cols = Math.floor(width / pitch) - less, bare = (cols - TOTAL % cols) % cols / cols, side = (width - cols * pitch) / width;
      if (!best || bare * 0.1 + side < best.cost) best = { pitch, cols, cost: bare * 0.1 + side };
    }
    Object.assign(grid, best);
    canvas.width = empty.width = grid.cols * grid.pitch;
    canvas.height = empty.height = Math.ceil(TOTAL / grid.cols) * grid.pitch;
    canvas.style.width = canvas.width / dots + "px";
    const ink = empty.getContext("2d"), size = square(grid.pitch);
    ink.fillStyle = "#2b2d35";
    for (let k = 0; k < TOTAL; k += 1) ink.fillRect(k % grid.cols * grid.pitch, Math.floor(k / grid.cols) * grid.pitch, size, size);
    order();
    paint();
  }

  function light(from, to, time) {
    const start = performance.now(), n = +taken.dataset.n;
    cancelAnimationFrame(drawing);
    const step = (now) => {
      const t = moves ? Math.min(1, Math.max(0, (now - start) / time)) : 1;
      lit = Math.round(from + (to - from) * (full ? t : 1 - Math.pow(1 - t, 3)));
      $("#much").textContent = full ? `${Math.floor(lit / n)} \u00D7` : `${Math.min(lit, n)} MB`;
      paint();
      if (t < 1) drawing = requestAnimationFrame(step);
    };
    step(start);
  }

  function take(fig) {
    const of = fig.closest("section").dataset.of;
    taken = fig;
    full = false;
    field.setAttribute("aria-pressed", false);
    figs.forEach((other) => {
      other.classList.toggle("on", other === fig);
      other.setAttribute("aria-pressed", other === fig);
    });
    $("#ofwhat").textContent = `of 8 GB ${of}. One square is 1 MB.`;
    order();
    light(0, +fig.dataset.n, 650);
  }

  function stopTour() {
    clearTimeout(tour);
    tour = -1;
  }

  // When it is reached: the download, the app, then its memory
  function weigh(k = 0) {
    if (tour < 0) return;
    take(figs[k]);
    if (k < 2) tour = setTimeout(() => weigh(k + 1), 1150);
  }

  figs.forEach((fig) => fig.addEventListener("click", () => { stopTour(); take(fig); }));
  field.addEventListener("click", () => {
    stopTour();
    if (full) return take(taken);
    full = true;
    field.setAttribute("aria-pressed", true);
    $("#ofwhat").textContent = `${taken.dataset.n} MB fits into 8 GB ${taken.closest("section").dataset.of}.`;
    light(lit, fits() * taken.dataset.n, 1500);
  });
  lit = +taken.dataset.n;
  layField();
  new ResizeObserver(() => layField()).observe(field);

  // The start: the chat writes the page, file by file

  let timers = [];
  const at = (ms, work) => timers.push(setTimeout(work, ms));
  const skips = ["wheel", "touchstart", "keydown", "pointerdown"];
  const come = (el) => el && el.classList.add("in");

  function finish() {
    if (!playing) return;
    playing = false;
    timers.forEach(clearTimeout);
    timers = [];
    skips.forEach((kind) => removeEventListener(kind, finish, true));
    root.classList.remove("intro");
    $$("[data-in]").forEach(come);
    count.textContent = badge.textContent = ids.length;
    ghost.textContent = "";
    form.classList.remove("typing");
    if (ask.hidden) asking(true);
    clearTimeout(dwell);
    dwell = setTimeout(() => read(Math.max(0, current)), 650);
  }

  function intro() {
    playing = true;
    token += 1;
    root.classList.add("intro");
    $$("[data-in]").forEach((el) => el.classList.remove("in"));
    skips.forEach((kind) => addEventListener(kind, finish, { capture: true, passive: true }));
    const lines = $$("[data-in]", term), tools = lines.slice(2);
    // What it is stands there at once; the rest is written around it.
    at(100, () => come($("#read .big")));
    at(260, () => come($("#read .lead")));
    if (!wide.matches) {
      lines.forEach(come);
      come(ask);
      at(480, () => come(diff));
      at(700, () => come($(".actions")));
      return at(1900, finish);
    }
    const said = files[0].dataset.ask;
    asking(false);
    chips.hidden = true;
    form.classList.add("typing");
    count.textContent = badge.textContent = "0";
    [...said].forEach((_, k) => at(520 + k * 52, () => { ghost.textContent = said.slice(0, k + 1); }));
    let t = 520 + said.length * 52 + 240;
    at(t, () => { ghost.textContent = ""; come(lines[0]); });
    at(t += 240, () => come(lines[1]));
    t += 420;
    at(t, () => come(diff));
    tools.forEach((tool, k) => at(t + k * 190, () => {
      come(tool);
      come(rows[k]);
      count.textContent = badge.textContent = k + 1;
      again(badge, "bump");
      stick();
    }));
    t += tools.length * 190;
    at(t, () => { come($(".commit")); come($(".actions")); });
    at(t + 320, () => { form.classList.remove("typing"); asking(true); come(ask); });
    at(t + 1100, finish);
  }

  function replay() {
    finish();
    token += 1;
    term.innerHTML = first;
    chips.innerHTML = firstChips;
    told = new Set([0]);
    (wide.matches ? code : window).scrollTo({ top: 0, behavior: "instant" });
    if (moves) intro(); else asking(true);
  }

  $("#new").addEventListener("click", replay);

  // The phone: a piece goes back to its place on it, and the whole screen lights up behind.

  function putBack(piece) {
    const wanted = piece && !piece.classList.contains("on") ? piece : null;
    pops.classList.toggle("one", !!wanted);
    pieces.forEach((other) => {
      other.classList.toggle("on", other === wanted);
      other.setAttribute("aria-pressed", other === wanted);
    });
    $$(".shots img", pops).forEach((shot) => shot.classList.toggle("on", !!wanted && shot.getAttribute("src") === wanted.getAttribute("href")));
  }

  pieces.forEach((piece) => { piece.setAttribute("role", "button"); piece.setAttribute("aria-pressed", false); });
  pops.addEventListener("click", (e) => {
    if (e.metaKey || e.ctrlKey || e.shiftKey) return;
    const piece = e.target.closest(".piece");
    if (piece) { e.preventDefault(); return putBack(piece); }
    if (e.target.closest(".ph")) putBack(pieces[pieces.findIndex((other) => other.classList.contains("on")) + 1]);
  });
  pops.addEventListener("keydown", (e) => {
    const piece = e.key === " " && e.target.closest(".piece");
    if (piece) { e.preventDefault(); putBack(piece); }
  });

  // Watching what is on screen

  if ("IntersectionObserver" in window) {
    const spy = new IntersectionObserver((entries) => entries.forEach((entry) => {
      if (entry.isIntersecting) show(files.indexOf(entry.target));
    }), { rootMargin: "-40% 0px -55% 0px" });
    const seen = new IntersectionObserver((entries) => entries.forEach((entry) => {
      if (!entry.isIntersecting) return;
      seen.unobserve(entry.target);
      entry.target.classList.add("seen");
      if (entry.target.id === "light" && moves) weigh();
    }), { rootMargin: "0px 0px -14% 0px" });
    files.forEach((file) => { spy.observe(file); seen.observe(file); });
  } else {
    files.forEach((file) => file.classList.add("seen"));
  }

  // A link to one file: there at once, without the start.
  const asked = files.find((file) => "#" + file.id === location.hash);
  if (asked && asked !== files[0]) {
    asked.scrollIntoView({ behavior: "instant", block: "start" });
    show(files.indexOf(asked));
  } else {
    show(0);
  }
  tally();
  addEventListener("resize", place);
  wide.addEventListener("change", () => { finish(); place(); });
  if (document.fonts) document.fonts.ready.then(place);
  if (root.classList.contains("intro")) intro();
})();
