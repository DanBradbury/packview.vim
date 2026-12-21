# Packview benchmarks

Run from the Packview repository root with [Professor Vim](https://github.com/DanBradbury/professor-vim) in a sibling directory. The CLI requires Ruby, a POSIX environment, Vim 9.2+, Git and tar. All fixtures are local.

```sh
../professor-vim/bin/professor bench
../professor-vim/bin/professor bench startup dev_dashboard
../professor-vim/bin/professor compare HEAD WORKTREE
../professor-vim/bin/professor compare HEAD^ HEAD startup_100 dashboard --samples 20
../professor-vim/bin/professor bench --json > /tmp/packview-bench.json
```

Each sample uses a fresh headless Vim and temporary home. Both revisions use the current benchmark scripts. The table reports median milliseconds per operation and median absolute deviation. Compare HEAD against itself to gauge noise before interpreting small changes.

[cases.yml](cases.yml) defines the inputs for [startup.vim](startup.vim) and [dev_dashboard.vim](dev_dashboard.vim). Add a row to test another size. Use the script name to run the group, or a case ID such as `startup_100` to run one row. IDs also identify budgets and historical results.

| Script | Timed operation |
| --- | --- |
| `startup` | Source Packview with 0, 10, 100 or 500 lazy declarations |
| `dashboard` | Open the dashboard with 100 missing plugins |
| `dev_dashboard` | Open five dev rows with zero, one or five Git checkouts, wait for Git status, or repaint an open dashboard |
| `filetype_miss` | Dispatch a FileType event with no match among 100 declarations, averaged over 200 calls |
| `lazy_command` | Invoke a command stub, load its local dev plugin and execute the command |

Fixture creation and verification run outside the timer. Startup excludes Vim process launch. Dashboard measurements cover synchronous command execution and exclude terminal painting.

## Generate a local report

Save the samples and render a Markdown summary with Python 3. Run from the repository root.

```sh
mkdir -p benchmark/results
../professor-vim/bin/professor bench --samples 12 --json > benchmark/results/timings.json &&
  python3 benchmark/report.py benchmark/results/timings.json > benchmark/results/summary.md
```

Replace `bench` with `compare HEAD WORKTREE` to show both revisions, percentage changes and paired differences. The report also accepts a subset of cases. It includes each diagnostic only when the necessary cases ran. Generated files in `benchmark/results/` stay local.

The startup diagnostic subtracts medians and divides by the number of additional declarations in each interval. A rising cost suggests checking for repeated work over earlier entries. The dashboard diagnostic holds the row count fixed and varies the number of repositories. Comparing first open to repaint shows how much work is specific to opening the dashboard. These diagnostics carry no pass/fail thresholds.

## Pull requests

The performance workflow runs integration tests and compares the PR base and head with the same benchmark suite. Professor Vim checks `professor.yml` in advisory mode. A confirmed slowdown appears in the summary and artifact. A failed fixture or invalid configuration fails the job. Calibrate budgets on repeated CI runs before switching to `mode: check`.

`dashboard_dev` times the initial command and verifies Git metadata afterward. `dashboard_dev_ready` includes the wait for all five statuses. The repaint case waits during setup. Measuring all three keeps deferred work visible.

```sh
../professor-vim/bin/professor compare main WORKTREE --advisory --profile --output benchmark/results/current
```

Open `benchmark/results/current/index.html` for run history and function-level changes. CI uploads the same files per run. To combine downloaded results, run `professor report run1/results.json run2/results.json > history.html`.
