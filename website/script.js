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
  const story = $("#story"), handset = $("#handset");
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
    if (story) slide(story, $(".on", story));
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
    ["issues", /issue|linear|ticket/],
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
    if (!hit) return fill(answer, "This chat only knows VibeDiff. Try: how light? accounts? pull requests? issues? from my phone? install", 24, my);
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
    if (!istates.hidden && !e.target.closest(".pick")) pickState(false);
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
    if (!istates.hidden) return pickState(false);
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

  // The panes of a pull request and of an issue: their tabs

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

  // The pull request: its files, what was said about a line, a review and the merge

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
  comments($("#issue-say"), $("#issue-said"));

  // The issues: their states, their tree, and the one that is open

  const ilist = $("#ilist"), issue = $("#issue"), istate = $("#istate"), istates = $("#istates"), branches = new Set();
  const states = { todo: "Todo", doing: "In Progress", ready: "Ready", later: "Backlog", done: "Done" };
  const priorities = { urgent: "Urgent", high: "High", mid: "Medium", low: "Low", none: "No priority" };
  const people = { linh: ["L", "#4f8a2a"], an: ["A", "#2f7fbf"], binh: ["B", "#5b62d6"], mai: ["M", "#55802b"] };
  const branchOf = (row) => `${row.dataset.key} ${$("b", row).textContent}`.toLowerCase().replace(/[^a-z0-9]+/g, "-").slice(0, 24).replace(/-$/, "");
  let opened = $(".irow.on", ilist);

  $$(".states button", ilist).forEach((tab) => tab.addEventListener("click", () => {
    $$(".states button", ilist).forEach((other) => {
      other.classList.toggle("on", other === tab);
      other.setAttribute("aria-pressed", other === tab);
    });
    $$(".irows", ilist).forEach((rows) => {
      rows.hidden = rows.dataset.state !== tab.dataset.state;
      if (!rows.hidden) again(rows, "swap");
    });
  }));
  $$(".twig", ilist).forEach((twig) => {
    const fold = () => twig.setAttribute("aria-expanded", !twig.parentNode.classList.toggle("shut"));
    twig.addEventListener("click", fold);
    twig.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); fold(); } });
  });
  $("#reload").addEventListener("click", (e) => {
    again(e.currentTarget, "spin");
    $$(".irows:not([hidden]) .irow", ilist).forEach((row, k) => {
      row.style.setProperty("--n", k);
      again(row, "come");
    });
  });

  function pickState(open) {
    istates.hidden = !open;
    istate.setAttribute("aria-expanded", open);
  }

  function setState(state) {
    const same = $$(`.irow[data-key="${opened.dataset.key}"]`, ilist);
    [$(".ring", istate), $("#ikey-dot"), ...same.map((row) => $(".ring", row)).filter(Boolean)].forEach((ring) => { ring.className = "ring " + state; });
    same.forEach((row) => { row.dataset.state = state; });
    $("span", istate).textContent = states[state];
  }

  function branched(row) {
    const has = branches.has(row.dataset.key), button = $("#branch");
    button.disabled = has;
    button.classList.toggle("did", has);
    $("span", button).textContent = has ? "Branch created" : "Create Branch";
    $("#branched").hidden = !has;
    $("#branched span").textContent = branchOf(row);
  }

  function openIssue(row) {
    const key = row.dataset.key, title = $("b", row).textContent, full = key === "SHOP-12", [letter, color] = people[row.dataset.who];
    opened = row;
    $$(".irow", ilist).forEach((other) => other.classList.toggle("on", other.dataset.key === key));
    $("#ikey").textContent = key;
    $("#ititle").textContent = title;
    $("#ifull").hidden = !full;
    $("#itext").hidden = full;
    $("#itext").textContent = row.dataset.text;
    $$(".said", $("#issue-said")).forEach((card) => { if (card.classList.contains("first")) card.hidden = !full; else card.remove(); });
    setState(row.dataset.state);
    $("#ipri .pri").className = "pri " + row.dataset.pri;
    $("#ipri span").textContent = priorities[row.dataset.pri];
    $("#iwho .face").textContent = letter;
    $("#iwho .face").style.setProperty("--f", color);
    $("#iwho span").textContent = row.dataset.who;
    $(".send", issue).dataset.say = `Linear issue ${key} “${title}”, https://linear.app/coffee-shop/issue/${key} `;
    branched(row);
    again($(".wpage", issue), "swap");
    issue.scrollIntoView({ behavior: moves ? "smooth" : "auto", block: "nearest" });
  }

  $$(".irow", ilist).forEach((row) => row.addEventListener("click", () => openIssue(row)));
  istate.addEventListener("click", () => pickState(istates.hidden));
  istates.addEventListener("click", (e) => {
    const choice = e.target.closest("button");
    if (!choice) return;
    setState(choice.dataset.state);
    pickState(false);
    again(istate, "renamed");
  });
  $("#branch").addEventListener("click", () => {
    branches.add(opened.dataset.key);
    branched(opened);
  });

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

  function countUp() {
    $$("[data-n]").forEach((el, k) => {
      const end = +el.dataset.n, start = performance.now() + 250 + k * 130;
      const step = (now) => {
        const t = Math.min(1, Math.max(0, (now - start) / 900));
        el.textContent = Math.round(end * (1 - Math.pow(1 - t, 3)));
        if (t < 1) requestAnimationFrame(step);
      };
      el.textContent = "0";
      requestAnimationFrame(step);
    });
  }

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

  // The phone: the page of a phone, drawn in a shadow root by phone.css. What is drawn of it works, and the three words above it follow.

  if (handset && handset.attachShadow) (() => {
    const phone = handset.attachShadow({ mode: "open" });
    phone.append($("#handset-page").content.cloneNode(true));
    handset.classList.add("live");
    handset.setAttribute("role", "group");
    handset.setAttribute("aria-label", "A phone with the page of VibeDiff: it can be used");
    story.hidden = false;
    const q = (find) => phone.querySelector(find), qq = (find) => [...phone.querySelectorAll(find)];
    const make = (tag, name, text) => { const el = document.createElement(tag); if (name) el.className = name; if (text != null) el.textContent = text; return el; };
    const many = (n, one) => `${n} ${n === 1 ? one : one + "s"}`;
    const counts = (plus, minus) => plus || minus ? [make("span", "plus", plus ? "+" + plus : ""), make("span", "minus", minus ? "−" + minus : "")] : [];
    const first = q("#project").innerHTML, tick = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
    const changed = [
      { name: "cart.ts", folder: "src/", plus: 5, minus: 7, mark: "M", lines: $(".rows.uni .w", diff) },
      { name: "receipt.ts", folder: "src/", plus: 4, minus: 0, mark: "M", lines: $('#pr .rows[data-file="receipt"] .w') },
      { name: "cart.test.ts", folder: "test/", plus: 9, minus: 0, mark: "?", lines: $('#pr .rows[data-file="test"] .w') },
    ];
    const hashes = ["4f2c1a9", "9b7e03d", "c81d5f2"];
    let stage, at, from, file, left, off, whole, pushes, timer = 0, noted = 0;

    function follow() {
      const step = at !== "chat" ? "review" : stage === "asks" ? "asks" : "works";
      $$("button", story).forEach((button) => {
        button.classList.toggle("on", button.dataset.step === step);
        button.setAttribute("aria-pressed", button.dataset.step === step);
      });
      slide(story, $(".on", story));
    }

    function see(where) {
      at = where;
      ["chat", "changes", "diff"].forEach((id) => { q("#" + id).hidden = id !== where; });
      qq("#tabbar button").forEach((button) => button.toggleAttribute("aria-current", button.dataset.area === (where === "diff" ? from : where)));
      if (where === "chat") latest();
      follow();
    }

    function latest() {
      const talk = q("#talk");
      talk.scrollTop = talk.scrollHeight;
    }

    function status(is) {
      const state = q("#state"), mark = q("#chat-mark"), sign = make("i", "sign " + is);
      if (is === "done") sign.innerHTML = tick;
      state.className = "doing " + is;
      state.replaceChildren(sign, make("span", "", is === "works" ? "Working" : "Done"));
      mark.hidden = is === "done";
      mark.className = "sign " + is;
      mark.textContent = "";
    }

    function answer(yes, atOnce) {
      if (stage !== "asks") return;
      stage = "works";
      q("#question").hidden = true;
      q("#talk").classList.remove("asking");
      q("#text").placeholder = "Message Claude";
      if (!yes) return end(false);
      status("works");
      q("#working").hidden = false;
      latest();
      follow();
      if (atOnce) end(true); else timer = setTimeout(() => end(true), moves ? 1700 : 500);
    }

    function end(ran) {
      clearTimeout(timer);
      stage = "done";
      const run = q("#run"), text = q("#text");
      run.className = ran ? "call" : "call failed";
      $("span", run).textContent = ran ? "Ran" : "Run";
      $(".count", run).textContent = ran ? "" : "Not run";
      q("#working").hidden = true;
      if (ran) {
        const said = make("div", "claude"), words = make("p");
        words.append(make("span", "", "All 7 tests pass. The coupon now comes off the subtotal, and the total never goes below zero. The receipt shows the coupon too, and a new test covers a free item."));
        said.append(words);
        q("#messages").append(said);
      }
      status("done");
      text.readOnly = false;
      list();
      latest();
      follow();
    }

    function send() {
      const text = q("#text"), words = text.value.trim();
      if (stage !== "done" || !words) return;
      const mine = make("div", "you");
      mine.append(make("p", "", words));
      q("#messages").append(mine, make("div", "note", "Nothing is sent from this page. On your phone, this goes to Claude on your Mac."));
      text.value = "";
      latest();
    }

    // The changes: what is checked goes into the commit, and what is committed is no change any more

    function list() {
      const chosen = left.filter((i) => !off.has(i)), sum = (of, key) => of.reduce((all, i) => all + changed[i][key], 0);
      const every = q("#all-files"), lines = make("span", "count"), badge = $("b", q('#tabbar [data-area="changes"]'));
      q("#files").replaceChildren(...left.map((i) => {
        const one = changed[i], row = make("li"), check = make("button", "check"), open = make("button"), what = make("span", "what"), size = make("span", "count");
        row.dataset.file = i;
        check.setAttribute("role", "checkbox");
        check.setAttribute("aria-checked", !off.has(i));
        check.setAttribute("aria-label", `${one.name} in the commit`);
        check.append(make("i"));
        what.append(make("strong", "", one.name), make("span", "", one.folder.slice(0, -1)));
        size.append(...counts(one.plus, one.minus));
        open.append(make("i", "ts", "TS"), what, size, make("span", "mark " + (one.mark === "?" ? "new" : one.mark), one.mark));
        row.append(check, open);
        return row;
      }));
      q("#no-changes").hidden = left.length > 0;
      every.hidden = !left.length;
      every.setAttribute("aria-checked", chosen.length === left.length ? "true" : chosen.length ? "mixed" : "false");
      lines.append(...counts(sum(chosen, "plus"), sum(chosen, "minus")));
      every.replaceChildren(make("i"), make("span", "", `${many(chosen.length, "file")} in the commit`), lines);
      badge.hidden = !left.length;
      badge.textContent = left.length;
      q("#review").hidden = !left.length || stage !== "done";
      q("#review-text").textContent = `${many(left.length, "file")} changed`;
      q("#review-count").replaceChildren(...counts(sum(left, "plus"), sum(left, "minus")));
      q("#commit").disabled = !chosen.length || !q("#message").value.trim();
    }

    function commit() {
      const message = q("#message"), subject = message.value.trim().split("\n")[0];
      if (q("#commit").disabled) return;
      left = left.filter((i) => off.has(i));
      pushes.unshift([subject, hashes[pushes.length % hashes.length]]);
      message.value = "";
      // A step of the chat that led to a change leads nowhere now.
      qq("button.call").forEach((call) => {
        if (left.includes(+call.dataset.file)) return;
        const still = make("div", "call");
        still.append(...call.childNodes);
        call.replaceWith(still);
      });
      q("#unpushed").replaceChildren(make("li", "group", `${many(pushes.length, "commit")} to push`), ...pushes.map(([text, hash]) => {
        const row = make("li", "commit"), box = make("div"), what = make("span", "what");
        what.append(make("strong", "", text));
        box.append(make("code", "", hash), what, make("span", "side", "now"));
        row.append(box);
        return row;
      }));
      list();
      const note = q("#note");
      note.textContent = "Committed";
      note.classList.add("on");
      clearTimeout(noted);
      noted = setTimeout(() => note.classList.remove("on"), 1600);
    }

    // One change: the lines of the website's own diffs, as a phone shows them

    function draw() {
      const rows = [];
      let folded = 0;
      const fold = () => { if (folded) rows.push(make("button", "", `${folded} unchanged lines`)); folded = 0; };
      $$(".ln", changed[file].lines).forEach((line) => {
        if (line.classList.contains("hid") && !whole.has(file)) { folded += 1; return; }
        fold();
        const kind = line.classList.contains("add") ? "a" : line.classList.contains("del") ? "r" : "", numbers = $$("u", line), row = make("div", kind), text = make("code");
        text.innerHTML = $("code", line).innerHTML;
        row.append(make("span", "", numbers[kind === "r" ? 0 : 1].textContent), text);
        rows.push(row);
      });
      fold();
      q("#diff-rows").replaceChildren(...rows);
    }

    function open(i, where) {
      if (!left.includes(i)) return;
      file = i;
      from = where;
      const one = changed[i], spot = left.indexOf(i), bar = q("#siblings");
      q("#diff-place").textContent = one.folder;
      q("#diff-name").textContent = one.name;
      q("#diff-count").replaceChildren(...counts(one.plus, one.minus));
      bar.hidden = q("#next").hidden = left.length < 2;
      $("nav", bar).replaceChildren(...left.map((k) => {
        const button = make("button", "", changed[k].name);
        button.dataset.file = k;
        button.toggleAttribute("aria-current", k === i);
        return button;
      }));
      bar.lastElementChild.textContent = `${spot + 1}/${left.length}`;
      q("#next").replaceChildren("Next file", make("small", "", changed[left[(spot + 1) % left.length]].name));
      draw();
      see("diff");
      q("#diff-scroll").scrollTop = 0;
    }

    function mention() {
      const text = q("#text");
      see("chat");
      text.value += (text.value && !/\s$/.test(text.value) ? " " : "") + `@${changed[file].folder}${changed[file].name} `;
      if (stage === "done") text.focus({ preventScroll: true });
    }

    function begin() {
      clearTimeout(timer);
      clearTimeout(noted);
      q("#project").innerHTML = first;
      [stage, from, file, left, off, whole, pushes] = ["asks", "chat", 0, [0, 1, 2], new Set(), new Set(), []];
      list();
      see("chat");
    }

    phone.addEventListener("click", (e) => {
      const hit = e.target.closest("button");
      if (!hit) return;
      if (hit.dataset.answer) {
        answer(hit.dataset.answer !== "3");
        if (hit.dataset.answer === "3") q("#text").focus({ preventScroll: true });
      } else if (hit.id === "refuse") answer(false);
      else if (hit.dataset.area) see(hit.dataset.area);
      else if (hit.id === "review") see("changes");
      else if (hit.classList.contains("call")) open(+hit.dataset.file, "chat");
      else if (hit.classList.contains("check")) {
        const i = +hit.parentElement.dataset.file;
        if (!off.delete(i)) off.add(i);
        list();
      } else if (hit.id === "all-files") {
        if (left.some((i) => off.has(i))) off.clear(); else left.forEach((i) => off.add(i));
        list();
      } else if (hit.closest("#files")) open(+hit.parentElement.dataset.file, "changes");
      else if (hit.closest("#siblings")) open(+hit.dataset.file, from);
      else if (hit.id === "next") open(left[(left.indexOf(file) + 1) % left.length], from);
      else if (hit.classList.contains("back")) see(from);
      else if (hit.id === "ask") mention();
      else if (hit.id === "commit") commit();
      else if (hit.closest("#diff-rows")) { whole.add(file); draw(); }
    });
    phone.addEventListener("submit", (e) => { e.preventDefault(); send(); });
    phone.addEventListener("input", (e) => { if (e.target.id === "message") q("#commit").disabled = !left.some((i) => !off.has(i)) || !e.target.value.trim(); });
    phone.addEventListener("keydown", (e) => {
      if (e.target.id === "text" && e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); send(); }
    });

    story.addEventListener("click", (e) => {
      const pressed = e.target.closest("button");
      if (!pressed) return;
      const step = pressed.dataset.step;
      if (step === "asks") return begin();
      if (stage === "asks") answer(true, step === "review"); else if (stage === "works" && step === "review") end(true);
      if (step === "works") see("chat"); else if (left.length) open(left[0], "changes"); else see("changes");
    });

    begin();
    // Nothing of it is shown before its styles are there, and its sizes are known only with them.
    q("link").addEventListener("load", () => {
      q("#project").style.visibility = "";
      if (at === "chat") latest();
    });
  })();

  // Watching what is on screen

  if ("IntersectionObserver" in window) {
    const spy = new IntersectionObserver((entries) => entries.forEach((entry) => {
      if (entry.isIntersecting) show(files.indexOf(entry.target));
    }), { rootMargin: "-40% 0px -55% 0px" });
    const seen = new IntersectionObserver((entries) => entries.forEach((entry) => {
      if (!entry.isIntersecting) return;
      seen.unobserve(entry.target);
      entry.target.classList.add("seen");
      if (entry.target.id === "light" && moves) countUp();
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
