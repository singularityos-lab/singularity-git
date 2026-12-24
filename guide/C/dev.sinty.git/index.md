---
title: Git
description: Branches, commits, changes and conflicts of your repositories.
---

## Open a repository

Press <kbd>Ctrl</kbd>+<kbd>O</kbd> and choose its folder. Several repositories can be open at once: they are listed in the sidebar with their branches. The app uses the `git` program and needs it to be installed.

## Commit

1. **Working Changes** lists the files you changed. Select one to see what is different.
2. **Stage** the files to include, or use **Stage All**.
3. Write a message and press <kbd>Ctrl</kbd>+<kbd>Enter</kbd>.

**Discard changes** brings a file back to its last commit. This cannot be undone.

## Branches

Click a branch to switch to it. **New Branch** creates one from the current commit and switches to it.

## Work with a remote

- **Fetch** looks for news without touching your files.
- **Pull** brings the changes in, only when they can be added on top of yours.
- **Push** sends your commits.

The status shows how many commits are to push and to pull.

## Conflicts

Files in conflict are listed on their own. Edit them, choose **Mark resolved**, then commit.

## Diffs in their own window

**View > Open Diff in New Window** keeps a file in view while you work on others.

## Keyboard shortcuts

- <kbd>Ctrl</kbd>+<kbd>O</kbd> Open a repository
- <kbd>Ctrl</kbd>+<kbd>Enter</kbd> Commit
- <kbd>Ctrl</kbd>+<kbd>R</kbd> or <kbd>F5</kbd> Refresh
- <kbd>Ctrl</kbd>+<kbd>W</kbd> Close the window
