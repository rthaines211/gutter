Step: fix.
Address Ryan's comment on PR {pr}: {comment}
Make the change on {branch}, push it, and wait for green again with `{pr_wait} {pr} --repo {repo_full} --until green`; if that file is missing, poll `gh pr checks {pr} --repo {repo_full}` as its own command instead. Reply on the PR with a comment carrying <!-- build-loop --> in a `--body-file`. Every comment or reply you post carries that marker, including replies to review bots. Do not merge.
