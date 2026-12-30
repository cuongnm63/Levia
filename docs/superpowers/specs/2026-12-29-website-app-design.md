# The website, built like the app

Decided on 29 December 2026. Lines marked (call) were decided while building and can be changed.

## Why

- About forty pages of similar apps were looked at: those that run coding agents, editors, git and diff tools, and a few well-known pages of Mac apps. Nearly all are dark, say in one line that they run many agents, and show a download button above a window that is cut off at the bottom.
- The ones that stay in mind do one thing differently: very large type with a phone beside it, a single moving object, a page that shows the product on itself, a strong color.
- None of them talks about reading what the agent wrote, and none about being light. Both are why VibeDiff exists.

## Approaches

Five were drawn, each as a first screen and as a whole page.

1. The headline is a diff: "You write the code" becomes "You read the code", and every part below is such a pair of lines. Fewest words, easiest to build.
2. The page is the app: three panes, its parts as files, the chat telling about them. It shows the product by being it. It is the most work, and a visitor has to see at once what it is.
3. A centered headline above a window that plays by itself: what the best pages of the kind do, and the least different.
4. A poster on the pink of the icon, with black type.
5. The page as a git log, a commit for each part.

The owner chose 2, and asked that every button can be clicked and moves.

## What was built

- Seven files at first: read, light, accounts, pull-requests, issues, phone, install. Issues, with its drawn panes, was taken out on 30 December 2026: the owner found it not needed. Light then got the size of the download and of the installed app, beside the memory. They scroll as one list in the middle pane, as the app shows all changes at once. So links work without JavaScript, and a narrow window gets an ordinary page.
- The headline of the first file is there in the first tenth of a second. The rest of the start is written around it by the chat in about four seconds, and any key, click or scroll ends it. `+` beside the chat plays it again. (call)
- The chat tells about the file on screen, takes typed questions about VibeDiff, and gets what Ask Claude and Send to Claude put in its input, as in the app. It speaks about VibeDiff in the third person: it is the page, not Claude. The disclaimer stays at the end.
- "Download VibeDiff for macOS?" looks like a question of Claude Code beside the code, and like the buttons of the phone page below 1000 pixels.
- A checkbox means read. Reading a file ticks it, and when all are ticked the question comes back. (call)
- The panes of a pull request and of an issue were pictures of the real window at first, cut to the pane. On 29 December 2026 the owner asked for fewer pictures, so they are drawn in the page now, as the app shows them, and what is drawn in them works: the Overview and the Diff of a pull request, its files and the mark of a comment on a line, Resolve, a review, and the merge once it is approved; the states and the tree of the issues, the state of the open issue and its branch; a comment on either. At 1440 points the middle pane is as wide as the pane of the app, and where it is narrower the facts stand below what is said, as in the app. The three pictures of the phone followed the same day, at first as a phone drawn by hand with three of its screens. The owner found that too little and wanted it in the middle, so the website runs the real page of a phone now, in a frame in the middle of the column, beside a Mac that is only played: every request of the page gets an invented answer, so all of its places work, from the files and the changes to pull requests, issues, scripts, the log, the branches and the accounts. What the played Mac does not do, such as a merge or a stash, it says in the page's own dialog, and a message for Claude gets a note that nothing is sent. The words of the pictures, It asks, It works and You review, stand above the frame, follow what it shows and lead there. Without JavaScript the pictures stand there as before. The owner found that phone annoying the same evening and asked for the pictures again, in a more playful form. Of four drawings they chose the close-up: a dark phone with three enlarged pieces of its screens standing out of it. A click sends a piece back to its place and lights up the whole screen.
- The changes of `cart.ts` are drawn in HTML: one column or side by side, and the unchanged lines open with a click.
- A click on any download link opens a dialog first: macOS blocks the app the first time, and the dialog says so and what to do then, before the file is there. Its Download is the link that was clicked; Cancel, Escape and a click beside it close it. Without JavaScript the links download at once, and the same steps stand in install.md. Asked for by the owner on 29 December 2026.
- A button to buy the author a coffee stands beside the download in install.md, and in the bar at the bottom. It is a link to their Ko-fi page, drawn here, as the page loads nothing from elsewhere. Asked for by the owner on 29 December 2026; Buy Me a Coffee itself pays out only where Stripe does.
- Its look was chosen from four drawings: a button of the page in a yellow of Ko-fi, with Ko-fi's cup, which its creator kit lets creators use to link to their page. The others were Ko-fi's own "Support me on Ko-fi" picture; Ko-fi's floating widget, which loads its script on every visit and floats over the bar at the bottom; and Ko-fi's panel in a dialog of the page, loaded by the click, which could not be tried, as Ko-fi does not load in a test browser.
- The first headline says "See every change your AI agents make." Its second line comes as a change when the page opens: "to your code." stands there for a second, is struck out on a red row, and the new words are typed in its place on a green one. Then the marks go, and the three words stand in the pink of the page. The owner asked for this on 29 December 2026 and chose it from three drawings; in the other two the diff stayed, as two colored rows or as its marks alone. Before that the three words fell in from above, tumbling and bouncing once, and a green mark behind them was built and taken back the same day: the page has enough green in its code.
- The headline said "Claude" at first. The owner wanted the marks of Claude and Codex to drop in, as the tiles of t3.codes fall while that page scrolls. Anthropic lets its marks be used only in material it approved, and OpenAI wants to be asked and wants none of its names or marks in a tagline, so the headline names no one. Its three words are underlined instead, and a note below them names the agents the app works with, Claude Code and Codex, in plain words: the pointer, the keyboard or a tap opens it. A question mark beside the words was drawn first; the owner wanted the underline alone. The line at the end of the page says that neither Anthropic nor OpenAI makes the app.
- The accounts are drawn as the app lists them since 1.8.1: a card for each with what it runs, who is logged in, In use or Switch, and the limits of its plan as bars. One of the three is of Codex. The account in use stands beside the chat with its two main limits and the number of the one nearest its end, and the buttons and sentences that put something in the chat name its tool, Claude or Codex. The numbers are invented. What an account runs is written in words where the app draws a sign: the marks of others stay off the page. Asked for by the owner on 29 December 2026, together with texts that no longer name only Claude Code: the line below the first headline, the title of the page and its description, and the headline of the issues. The phone still says Claude, since only Claude Code asks and tells there.
- Nothing looks like a control without being one. Without JavaScript, what needs it is not drawn.
- The measured figures are those of the README. They were bars at first, which the owner found monotonous. Of four drawings, a number in very thin letters, squares, a scale and balloons, they chose the squares on 30 December 2026, with the size of the app beside its memory: 8 GB as 8,192 squares of 1 MB, of which VibeDiff lights 9 to 128. They were published the same day, and the owner did not understand them on the page: nothing said that the field was the memory of a Mac. Of three clearer drawings, two bars, the squares with names and the scale, they chose the bars: the memory of a Mac (8 GB) and its disk (256 GB), each with a thin line for VibeDiff, its figure in a sentence, and the other figures as buttons.
- The picture that a link to the website shows is drawn for that, 1200 by 630 pixels, and names no version. Of three drawings the owner chose the headline beside the question with the buttons of the phone; the other two were the window with a diff below the headline, and the headline as two added lines.

## Not done

- No release notes on the page: Releases leads to GitHub.
- The figures were not measured again with the window as it is since its header got tabs.
- The clicks were checked with a script that drives a browser; it is not in the repository.
