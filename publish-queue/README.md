# Daily drip publishing (1 page per day)

New pages are staged here and go live one at a time, automatically, so the site
never changes in bulk.

- `queue.json`: ordered list. Each entry is one page: `{ "name": "...", "paths": ["jobs-daily/x.json"] }`.
- `files/<repo path>`: the staged files, at the exact path they will have on the site.
- `.github/workflows/daily-publish.yml` runs every day at 08:00 IST and runs
  `node scripts/publish-next.mjs`, which moves the first entry into place and commits it.
- It never overwrites an existing file and does nothing when the queue is empty.
- Deploy site then publishes it within 2 hours (its own schedule).

To pause: disable the "Daily publish (one page)" workflow in GitHub Actions, or empty `queue.json`.
To add a page: put its files under `files/` and append an entry to `queue.json`.
