# The window with tabs in its header

The look of the Mac app after the one of the phone: the same colors, the same places, more of them at once. Of three proposals the user chose A, "Tabs up here", and asked for that one alone.

"(call)" marks a choice made here, open to correction.

## Decided by the user

- Option A as it was drawn, nothing of the others.
- The code pane stays as it is: the colors of the syntax and of changes, the marks beside the lines, a click that opens a change. Only the frame around it is new.
- Always dark, on the Mac and on the phone. There is no light look any more.
- Claude stays its own terminal window.

## The window

    project / branch     Code  Changes 4  Pull requests 2  Issues  History     script  run  stop  search  settings
    list                 | path, counts, ways to see changes                  | chats            Asks  account
                         | tabs of files                                 1/4  | Claude Code
                         | code                                               |
    message, commit      | Ask Claude                            Next file    |
    Terminal   dev localhost:5173   Scripts                                                    Node 22.22.0   ?

- `NavigationTabs` is the choice of what the window shows, in the middle of the toolbar. It takes the place of the icons at the left edge. In a narrow window only the shown one keeps its name.
- `StatusBar` has what runs: the terminal, each running script with the address it serves (read from its output), the list of scripts, the version of Node.js, the tutorial.
- Three columns on one background, with lines of one pixel between them. The list has 296 points at first, the chat 436.
- Pink is for what is chosen and for what is usually next: Commit, Next file, Approve. Everything else is gray.
- Next file goes through the list of changes in its order. Ask Claude sends the open file, or what is selected in it.
- Asks, in yellow, stands beside the account while Claude waits for an answer.

## Where things went

- The git log is a screen of its own, History, no longer a tab below the code.
- The message of a commit is always below the list of changes.
- The changes are one list at first; the tree is a click away, and the choice is kept.
- The list of scripts stays below the files, and Scripts in the bar at the bottom shows or hides it. (call)
- In the header of a pull request, the link and the browser are in the menu "…". In a narrow window the merge button goes there first, then Review, then Send to Claude. (call)
- The drawing had a magnifier above the pull requests. They have no search, so Refresh stays there. (call)

## Colors

`Theme` has those of `remote.css`. They are plain values: `NSApp.appearance` is dark from the launch on, so menus, sheets and fields of the system are dark as well.

Claude Code chooses the colors of its terminal itself, with `/theme`.
