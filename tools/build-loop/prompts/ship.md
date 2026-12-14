Step: ship.
Push {branch}. Open the PR against main with the file-pr skill. Babysit it with pr-wait --until green. Screenshots: copy those from {log_dir}/shots/ into docs/screenshots/{entry_id}/ on the branch, commit and push them, and link them as images in the PR body. If there are none, say so in the PR body. Put the PR number in pr and a "what to test" list in summary. Do not merge.
