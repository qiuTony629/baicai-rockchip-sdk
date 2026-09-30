# Git migration

This SDK is now a single Git repository on branch `main`. The initial commit
contains the existing source tree, including local changes and new source files.
Build output is kept on disk but excluded from version control.

The original project commits are recorded in `projects.tsv`. Their histories,
indexes, manifests, staged changes and unstaged changes are preserved outside
the SDK at:

`/home/steve/baicai-lubancat-repo-backup-20260930-mAZ2q2`

`repo-and-git-metadata.tar` contains `.repo` and the original nested `.git`
entries. The archive was compared with the original metadata before removal;
its checksum is in `repo-and-git-metadata.tar.sha256`.
Extract only into a separate recovery directory, not over this Git checkout.
Historical commits are in this backup, not merged into the new Git history.

Use regular `git status`, `git add`, `git commit`, and `git clone` commands.
No remote has been configured. The SDK's `manifest` target now writes
`git-info.txt`; releases and rootfs debug information use that filename too.
Release `local.patch` contains tracked working-tree changes relative to HEAD;
new untracked files are listed in `git-info.txt` but are not included in the patch.
