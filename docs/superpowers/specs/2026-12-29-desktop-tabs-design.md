# The window with tabs in its header

The look of the Mac app after the one of the phone: the same colors, the same places, more of them at once. Of three proposals the user chose A, "Tabs up here", and asked for that one alone.

"(call)" marks a choice made here, open to correction.

## Decided by the user

- Option A as it was drawn, nothing of the others.
- The code pane stays as it is: the colors of the syntax and of changes, the marks beside the lines, a click that opens a change. Only the frame around it is new.
- Always dark, on the Mac and on the phone. There is no light look any more.
- Claude stays its own terminal window.

## The window

    project / branch     Code  Changes 4  Pull requests 2  Issues          script  run  stop  search  settings
    list                 | path, counts, ways to see changes                  | chats            Asks  account
                         | tabs of files                                 1/4  | Claude Code
                         | code                                               |
    message, commit      | Ask Claude                            Next file    |
    Terminal   dev localhost:5173   Scripts   History                                          Node 22.22.0   ?

- `NavigationTabs` is the choice of what the window shows, in the middle of the toolbar. It takes the place of the icons at the left edge. In a narrow window only the shown one keeps its name.
- `StatusBar` has what runs: the terminal, each running script with the address it serves (read from its output), the list of scripts, the history, the version of Node.js, the tutorial.
- Three columns on one background, with lines of one pixel between them. The list has 296 points at first, the chat 436.
- Pink is for what is chosen and for what is usually next: Commit, Next file, Approve. Everything else is gray.
- Next file goes through the list of changes in its order. Ask Claude sends the open file, or what is selected in it.
- Asks, in yellow, stands beside the account while Claude waits for an answer.

## Where things went

- The git log is a tab below the code, opened with History in the bar at the bottom.
- The message of a commit is always below the list of changes.
- The changes are one list at first; the tree is a click away, and the choice is kept.
- The list of scripts stays below the files, and Scripts in the bar at the bottom shows or hides it. (call)
- In the header of a pull request, the link and the browser are in the menu "…". In a narrow window Review goes first, then Send to Claude. (call)
- A pull request and an issue have two columns, chosen from three drawings: what it is about and what was said in the middle, and at the right, 236 points wide, the facts, which stay while the text scrolls. The other two were a card with what is left to do above the text, which pushes the text down, and the code of all files on one page with the issues as a board, which hides the list.
- What comes next stands at the end of the facts: Merge, with the reason above it when it cannot be done yet, or Create Branch. The menu "…" has both too, as the Diff page has no facts.
- The changed files are below the facts: the Diff page has them as well, but one click from the overview was there before. (call)
- Up to five checks are shown by name; of more, how they are together and those that did not pass. (call)
- With less than 720 points for the page, facts and button are below the title. (call)
- The drawing had a magnifier above the pull requests. They have no search, so Refresh stays there. (call)

## Colors

`Theme` has those of `remote.css`. They are plain values: `NSApp.appearance` is dark from the launch on, so menus, sheets and fields of the system are dark as well.

Claude Code chooses the colors of its terminal itself, with `/theme`.

## Changed after a day of use

The user asked for these on 29 December 2026, after 1.8.0:

- History was a tab at the top and a screen of its own. It is in the bar at the bottom now, after Terminal and Scripts, and the log is a tab below the code again, as it was before 1.8.0.
- Option with 1, 2 and 3 are Terminal, Scripts and History, in the order of the bar. They were Scripts, Git Log and Terminal.
- The header named the issue of Linear that the branch belongs to, beside the branch. It does not any more; the page of an issue and a pull request still know it.
- The rows of Start a chat showed nothing below the pointer. The mark follows the pointer now, as in the list of projects.
- The windows beside the main one still had the look of macOS: the commit and the history of a file, Keyboard Shortcuts, Remote Access and Welcome, with a gray title bar and the buttons, boxes, switches, fields and menus of the system. They have the background of the main window up to the top edge now, a thin line below the title, and the controls that the main window draws itself. The same goes for Find in Files, the sheets (a group of projects, the files to revert, the settings of a project), the comment on a line, the guide and the buttons that reopen a terminal or a chat.
- Every question was an alert of macOS, with its own gray and the accent color of the Mac. They are sheets of the app now (`Question`): the title, the text, what is typed there, and the answers at the right, the usual one in pink. Return and Escape answer as before, and what cannot be undone still wants a click.
- Below the code stood Ask Claude and, at the right, Next file with the name of that file. Now Prev is at the left and Next at the right, each with its keys on it, so that nobody has to look them up: ⌘P and ⌘N, the usual ones from now on, while ⌘[ and ⌘] go on working. At an end the button is dimmed and stays in its place. Where a button leads is in its tooltip. Ask Claude stands beside Prev.
- Choosing Changes, with its tab or its keys, opens the first change, unless a change is open already: who goes there wants to read them.
- The column at the right of a pull request is narrow, and long names of branches and issues ran over each other in it. They are below the title now, where they have room, and every row of the column is one line. The menu behind the three dots became buttons in the header: open, copy the link, copy the branch, and ask for a review or merge where that is possible. Only a narrow pane still has the menu. An issue has the same buttons, and keeps the menu for the rest.
- About VibeDiff was the panel of macOS. It is a window of the app with the icon, the version and the two links. The comment on a line and the list of reviewers, which are popovers, have the background of the app instead of the gray material.
