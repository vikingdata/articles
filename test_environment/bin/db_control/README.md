# dbmanage

`db_control.sh` starts, stops, restarts and reports the status of databases
through systemd on Ubuntu. Database names and their systemd units are read
from a YAML file with `yq`.

## Contents

| File | Purpose |
|---|---|
| `db_control.sh` | The script (one `main` function) |
| `databases_startstop.yaml` | Database name to systemd unit list |
| `README.md` | This file |

## Requirements

- Ubuntu with systemd running as the init system
- bash 5 or later (Ubuntu ships bash 5.2; the script checks and exits if older)
- `yq`: either `sudo apt install yq` or `sudo snap install yq` (both are supported)
- `sudo` rights to start and stop services (not needed when run as root)

Every run except `--help` checks these first and exits with code 2 if any is missing:

| Check | How |
|---|---|
| `systemd` package installed | `dpkg-query -W systemd` |
| `systemctl` available | `command -v systemctl` |
| systemd is the running init system | `/run/systemd/system` exists (fails in most containers, and in WSL without systemd enabled) |
| `yq` package installed | `dpkg-query -W yq`, or `snap list yq` |

A `yq` binary installed by hand (not through apt or snap) is accepted with a note.

## Install

```bash
sudo mkdir -p /testenv
sudo cp databases_startstop.yaml /testenv/
chmod +x db_control.sh
```

Edit `/testenv/databases_startstop.yaml` and keep only the databases you have installed.

## Usage

```
db_control.sh [ACTION] [DB1,DB2,...] [--file PATH] [--exclude DB3,DB4] [--keep-others]
db_control.sh --check-config [--file PATH]
db_control.sh --check-service NAME[,NAME] [--file PATH]
db_control.sh --is-running NAME[,NAME] [--file PATH]
db_control.sh --status [NAME[,NAME]] [--file PATH]

  ACTION          start | stop | restart | status    (default: stop)
  DBs             Comma-separated database names     (default: all)
  -f, --file      YAML database list (default: /testenv/databases_startstop.yaml)
  -x, --exclude   Comma-separated names never to stop
  -k, --keep-others  With start: do not stop the other running databases
  -c, --check-config Print a one-line report per database, then exit
  --check-service NAME  Print active/inactive/failed and installed/not-installed, then exit
  --is-running NAME     Print yes/no, then exit (exit code 0 only if all running)
  --status [NAME]       Same as the status action (default: all)
```

## Behavior

Every database goes through two checks before anything is done to it:

1. **Exists:** `systemctl list-units --all --type=service <unit> --no-legend`.
   If the unit is installed but not loaded yet, `systemctl list-unit-files` is
   checked as well.
2. **Running:** the exit code of `systemctl status <unit>`
   (0 = running, 3 = not running).

| Action | Rule |
|---|---|
| `start` | Must exist and must not be running. Already running: warning, skipped. |
| `stop` | Must be running. Not running: warning, skipped. |
| `restart` | Warning if not running, then restarts it (which starts it). |
| `status` | Shows the state from `list-units` plus `systemctl status`. |

- With no arguments, every running database in the list is stopped.
- `start` first checks that every database you named exists. If any is missing
  or unknown, it stops with an error and changes nothing. Otherwise it stops all
  other running databases, then starts the ones you named.
- `--keep-others` starts only the named databases and stops nothing else.
- `--exclude` protects the named databases from being stopped.
- After each start, stop or restart, the new state from `list-units` is printed.

## Config check

`--check-config` prints one line per database in the YAML file, with the fields
separated by single spaces, then exits without changing anything:

```
NAME INSTALLED CAN_START_STOP RUNNING
mariadb yes yes no
mongodb no no no
postgresql-wal yes yes yes
```

- `INSTALLED`: the unit shows up in `systemctl list-units --all` or `systemctl list-unit-files`.
- `CAN_START_STOP`: systemd reports both `CanStart=yes` and `CanStop=yes` for the unit.
- `RUNNING`: `systemctl status` reports it as running.

## Single-service checks

These only report and change nothing. Each takes one name or a comma-separated list.

| Command | Output | Exit code |
|---|---|---|
| `--check-service mysql` | `mysql inactive installed`: the state (`active`, `inactive` or `failed`), then `installed` or `not-installed` | 0, or 2 for an unknown name |
| `--is-running mysql` | `mysql yes` or `mysql no` | 0 if all running, 1 if any is not, 2 for an unknown name |
| `--status mysql` | Same as the `status` action | 0 |

Because of the exit code, `--is-running` works directly in scripts:

```bash
./db_control.sh --is-running postgresql-wal && echo "postgresql-wal is up"
```

## Examples

```bash
./db_control.sh                           # stop all databases
./db_control.sh stop --exclude oracle        # stop all except oracle
./db_control.sh start postgresql-wal,mysql   # stop others, start these two
./db_control.sh start tidb --keep-others     # start tidb only
./db_control.sh restart mongodb
./db_control.sh status -f ./my_dbs.yaml
./db_control.sh --check-config
```

## Default database list

`databases_startstop.yaml` ships with these 11 services:

| Name | systemd unit |
|---|---|
| `mysql` | `testenv-mysql.service` |
| `postgresql-wal` | `testenv-postgresql-wal.service` |
| `postgresql-rep` | `testenv-postgresql-rep.service` |
| `mssql` | `testenv-mssql.service` |
| `mongodb` | `testenv-mongodb.service` |
| `tidb` | `testenv-tidb.service` |
| `yugabytedb` | `testenv-yugabytedb.service` |
| `cockroachdb` | `testenv-cockroachdb.service` |
| `oracle` | `testenv-oracle.service` |
| `percona-cluster` | `testenv-percona-cluster.service` |
| `mariadb-innodb-cluster` | `mariadb-innodb-cluster.service` |

The name on the left is what you type on the command line. Edit the file to
add, remove or rename entries.
