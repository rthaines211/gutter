Step: prove.
Entry {entry_id} in {repo}: gutter-server = server entry, gutter = screen entry.
Run the repo's tests. Server entries also run tools/build-loop/lcs-check {worktree}. Screen entries build the Mac app, launch it against a throwaway LCS started with lcs-check --keep, and save screenshots of the screens the plan touched to {log_dir}/shots/. The ship entry also runs spctl --assess on the notarized app. If notarization or signing needs a credential that is not already set up on this Mac, stop with status needs-ryan.
