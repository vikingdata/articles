#!/usr/bin/env bash
#
# db_control.sh - Start, stop, restart, or check status of databases via systemd.
#
# Usage:
#   db_control.sh [ACTION] [DB1,DB2,...] [--file PATH] [--exclude DB3,DB4]
#                 [--keep-others]
#
#   ACTION        start | stop | restart | status    (default: stop)
#   DBs           Comma-separated database names     (default: all)
#   --file, -f    YAML database list (default: /testenv/databases_startstop.yaml)
#   --exclude     Comma-separated names never to stop
#   --keep-others With start: do NOT stop the other running databases
#   --check-config Print one line per database and exit:
#                  NAME INSTALLED CAN_START_STOP RUNNING   (yes/no values)
#   --check-service NAME[,NAME]  Print "NAME active|inactive|failed
#                  installed|not-installed", then exit
#   --is-running NAME[,NAME]     Print "NAME yes|no", then exit
#                  (exit code 0 only if all are running)
#   --status [NAME[,NAME]]       Same as the status action (default: all)
#
# YAML file: a "databases:" map of name -> systemd unit
#   databases:
#     mysql: testenv-mysql.service
#     oracle: testenv-oracle           # '.service' added if omitted
#
# Checks done for every database:
#   exists   -> systemctl list-units --all --type=service <unit> --no-legend
#   running  -> systemctl status <unit>   (exit 0 = running, 3 = not running)
#
#   start    must exist and NOT be running, else warning and skip
#   stop     must be running, else warning and skip
#   restart  warns if not running, then restarts (which starts it)
#
# By default every running database is stopped. On start, all running
# databases EXCEPT the ones being started are stopped first.
#
# Examples:
#   db_control.sh                             # stop ALL databases
#   db_control.sh stop --exclude oracle       # stop all except oracle
#   db_control.sh start postgresql-wal,mysql  # stop others, start these two
#   db_control.sh start tidb --keep-others    # start tidb, leave others alone
#   db_control.sh restart mongodb             # restart one database
#   db_control.sh status                      # systemd status of all
#   db_control.sh --check-config              # one-line report per database
#   db_control.sh --check-service mysql       # mysql inactive installed
#   db_control.sh --is-running mssql && echo up
#   db_control.sh --status postgresql-rep
#
# Requires bash 5+, systemd and yq (apt or snap), checked at startup. Runs systemctl through sudo when not root.

main() {
    # -------------------- Require bash 5 or newer ---------------------
    if [[ -z ${BASH_VERSINFO[0]} ]] || (( BASH_VERSINFO[0] < 5 )); then
        echo "ERROR: bash 5 or newer is required (this is bash ${BASH_VERSION:-unknown})" >&2
        echo "       Run it with: bash db_control.sh ...   or install bash 5" >&2
        return 2
    fi

    local db_file="/testenv/databases_startstop.yaml"
    local action="stop" db_list="" exclude_list="" keep_others=0 check_config=0 rc=0
    local query=""          # check-service | is-running
    local -A DB_UNITS=() EXPLICIT=()
    local -a targets=() excludes=() all_dbs=() op_db=() op_act=()
    local db unit ex skip name t i act info st load active sub
    local SUDO=""
    (( EUID != 0 )) && SUDO="sudo"

    # ---------------------------- Parse args --------------------------
    while (( $# )); do
        case "$1" in
            start|stop|restart|status) action="$1" ;;
            -x|--exclude)
                [[ -z $2 ]] && { echo "ERROR: $1 needs a value" >&2; return 2; }
                exclude_list="$2"; shift ;;
            -f|--file)
                [[ -z $2 ]] && { echo "ERROR: $1 needs a value" >&2; return 2; }
                db_file="$2"; shift ;;
            -k|--keep-others) keep_others=1 ;;
            -c|--check-config) check_config=1 ;;
            --check-service|--is-running)
                [[ -z $2 || $2 == -* ]] && { echo "ERROR: $1 needs a database NAME" >&2; return 2; }
                query="${1#--}"
                db_list="${db_list:+$db_list,}$2"; shift ;;
            --status)
                action="status"
                if [[ -n $2 && $2 != -* ]]; then db_list="${db_list:+$db_list,}$2"; shift; fi ;;
            -h|--help)
                sed -n '2,50p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
                return 0 ;;
            -*) echo "ERROR: unknown option '$1'" >&2; return 2 ;;
            *)  db_list="${db_list:+$db_list,}$1" ;;
        esac
        shift
    done

    # ------------- Check required packages: systemd and yq -------------
    local dep_err=0 have_dpkg=0
    command -v dpkg-query >/dev/null 2>&1 && have_dpkg=1

    # systemd: package installed, systemctl present, and systemd running as init
    if (( have_dpkg )) && [[ $(dpkg-query -W -f='${Status}' systemd 2>/dev/null) != "install ok installed" ]]; then
        echo "ERROR: package 'systemd' is not installed (sudo apt install systemd)" >&2
        dep_err=1
    elif ! command -v systemctl >/dev/null 2>&1; then
        echo "ERROR: systemctl not found - this script requires systemd" >&2
        dep_err=1
    elif [[ ! -d /run/systemd/system ]]; then
        echo "ERROR: systemd is installed but not running as the init system" >&2
        echo "       (common inside containers and WSL without systemd enabled)" >&2
        dep_err=1
    fi

    # yq: apt package, snap package, or a yq binary installed by hand
    if (( have_dpkg )) && [[ $(dpkg-query -W -f='${Status}' yq 2>/dev/null) == "install ok installed" ]]; then
        :                                                   # apt package
    elif command -v snap >/dev/null 2>&1 && snap list yq >/dev/null 2>&1; then
        :                                                   # snap package
    elif command -v yq >/dev/null 2>&1; then
        echo "NOTE:  yq found at $(command -v yq) but not as an apt or snap package" >&2
    else
        echo "ERROR: package 'yq' is not installed" >&2
        echo "       Install with: sudo apt install yq   (or: sudo snap install yq)" >&2
        dep_err=1
    fi
    if (( dep_err == 0 )) && ! command -v yq >/dev/null 2>&1; then
        echo "ERROR: yq package is installed but the 'yq' command is not on PATH" >&2
        dep_err=1
    fi
    (( dep_err )) && return 2

    # --------------- Load dictionary from YAML file (yq) --------------
    if [[ ! -r $db_file ]]; then
        echo "ERROR: database file '$db_file' not found or not readable" >&2
        return 2
    fi

    # Two yq flavours exist with different syntax:
    #   apt  'yq' -> Python jq wrapper (jq syntax, type "object")
    #   snap 'yq' -> mikefarah Go yq v4  (type "!!map")
    local yq_type yq_entries yq_go=0
    yq --version 2>&1 | grep -qi mikefarah && yq_go=1
    if (( yq_go )); then
        yq_type=$(yq '.databases | type' "$db_file" 2>&1) \
            || { echo "ERROR: yq could not parse '$db_file': $yq_type" >&2; return 2; }
        [[ $yq_type == "!!map" ]] || yq_type="missing"
    else
        yq_type=$(yq -r '.databases | type' "$db_file" 2>&1) \
            || { echo "ERROR: yq could not parse '$db_file': $yq_type" >&2; return 2; }
        [[ $yq_type == "object" ]] || yq_type="missing"
    fi
    if [[ $yq_type == "missing" ]]; then
        echo "ERROR: no 'databases:' map in '$db_file'" >&2
        return 2
    fi
    if (( yq_go )); then
        yq_entries=$(yq '.databases | to_entries | .[] | .key + " " + ((.value // "") | tostring)' "$db_file")
    else
        yq_entries=$(yq -r '.databases | to_entries[] | "\(.key) \(.value // "")"' "$db_file")
    fi

    while read -r name unit _extra; do
        [[ -z $name ]] && continue
        if [[ -z $unit ]]; then
            echo "WARNING: $db_file: no systemd unit for '$name' - ignored" >&2
            continue
        fi
        [[ $unit == *.* ]] || unit="$unit.service"        # add .service
        DB_UNITS[$name]="$unit"
    done <<< "$yq_entries"

    if (( ${#DB_UNITS[@]} == 0 )); then
        echo "ERROR: no databases defined in '$db_file'" >&2
        return 2
    fi
    mapfile -t all_dbs < <(printf '%s\n' "${!DB_UNITS[@]}" | sort)

    # ------------------- --check-config: report and quit ----------------
    # NAME INSTALLED CAN_START_STOP RUNNING  (space separated, yes/no)
    if (( check_config )); then
        local installed can_ss running can_start can_stop
        echo "NAME INSTALLED CAN_START_STOP RUNNING"
        for db in "${all_dbs[@]}"; do
            unit="${DB_UNITS[$db]}"
            installed="no"; can_ss="no"; running="no"
            if systemctl list-units --all --type=service "$unit" --no-legend --plain 2>/dev/null | grep -q . \
               || systemctl list-unit-files --type=service "$unit" --no-legend 2>/dev/null | grep -q .; then
                installed="yes"
                can_start=$(systemctl show -p CanStart --value "$unit" 2>/dev/null)
                can_stop=$(systemctl show -p CanStop --value "$unit" 2>/dev/null)
                [[ $can_start == "yes" && $can_stop == "yes" ]] && can_ss="yes"
                systemctl status "$unit" --no-pager >/dev/null 2>&1 && running="yes"
            fi
            echo "$db $installed $can_ss $running"
        done
        return 0
    fi

    # ------------- --check-service / --is-running: report and quit -----
    if [[ -n $query ]]; then
        local qrc=0 all_running=1 qstate
        IFS=',' read -r -a targets <<< "${db_list// /}"
        for db in "${targets[@]}"; do
            [[ -z $db ]] && continue
            if [[ -z ${DB_UNITS[$db]+x} ]]; then
                echo "ERROR: unknown database '$db' (known: ${all_dbs[*]})" >&2
                qrc=2; all_running=0; continue
            fi
            unit="${DB_UNITS[$db]}"
            if ! systemctl list-units --all --type=service "$unit" --no-legend --plain 2>/dev/null | grep -q . \
               && ! systemctl list-unit-files --type=service "$unit" --no-legend 2>/dev/null | grep -q .; then
                if [[ $query == "check-service" ]]; then
                    echo "$db inactive not-installed"
                else
                    echo "$db no"; all_running=0
                fi
                continue
            fi
            if [[ $query == "check-service" ]]; then
                # Reduce systemd's states to active / inactive / failed
                qstate=$(systemctl is-active "$unit" 2>/dev/null)
                case "$qstate" in
                    active|activating|reloading|deactivating|refreshing) qstate="active" ;;
                    failed) ;;
                    *) qstate="inactive" ;;
                esac
                echo "$db $qstate installed"
            elif systemctl status "$unit" --no-pager >/dev/null 2>&1; then
                echo "$db yes"
            else
                echo "$db no"; all_running=0
            fi
        done
        if [[ $query == "is-running" ]] && (( qrc == 0 && ! all_running )); then
            qrc=1
        fi
        return "$qrc"
    fi

    # ---------------------- Resolve what to do ------------------------
    if [[ -n $db_list ]]; then
        IFS=',' read -r -a targets <<< "${db_list// /}"
        for t in "${targets[@]}"; do [[ -n $t ]] && EXPLICIT[$t]=1; done
    else
        targets=("${all_dbs[@]}")
    fi
    IFS=',' read -r -a excludes <<< "${exclude_list// /}"

    # On start, verify every requested database exists BEFORE anything is
    # stopped, so a typo or missing service never takes the others down.
    if [[ $action == "start" ]]; then
        local missing=0
        for db in "${targets[@]}"; do
            [[ -z $db ]] && continue
            if [[ -z ${DB_UNITS[$db]+x} ]]; then
                echo "ERROR:   unknown database '$db' (known: ${all_dbs[*]})" >&2
                missing=1; continue
            fi
            unit="${DB_UNITS[$db]}"
            if ! systemctl list-units --all --type=service "$unit" --no-legend --plain 2>/dev/null | grep -q . \
               && ! systemctl list-unit-files --type=service "$unit" --no-legend 2>/dev/null | grep -q .; then
                echo "ERROR:   $db ($unit) does not exist on this system" >&2
                missing=1
            fi
        done
        if (( missing )); then
            echo "ERROR:   nothing was started or stopped" >&2
            return 1
        fi
    fi

    # Build the list of operations. On start (without --keep-others) every
    # other database is queued for "stop-other" ahead of the requested starts.
    if [[ $action == "start" ]] && (( ! keep_others )); then
        for db in "${all_dbs[@]}"; do
            [[ -n ${EXPLICIT[$db]+x} ]] && continue
            op_db+=("$db"); op_act+=("stop-other")
        done
    fi
    for db in "${targets[@]}"; do
        [[ -n $db ]] && { op_db+=("$db"); op_act+=("$action"); }
    done

    # ----------------------------- Run --------------------------------
    for i in "${!op_db[@]}"; do
        db="${op_db[$i]}"; act="${op_act[$i]}"

        # Excluded databases are never touched
        skip=0
        for ex in "${excludes[@]}"; do [[ $ex == "$db" ]] && skip=1; done
        if (( skip )); then
            [[ $act != "stop-other" ]] && echo "SKIP:    $db (excluded)"
            continue
        fi

        if [[ -z ${DB_UNITS[$db]+x} ]]; then
            echo "ERROR:   unknown database '$db' (known: ${all_dbs[*]})" >&2
            rc=1; continue
        fi
        unit="${DB_UNITS[$db]}"

        # 1. Does the service exist?  list-units needs --all to show stopped
        #    units; list-unit-files catches installed units not yet loaded.
        info=$(systemctl list-units --all --type=service "$unit" --no-legend --plain 2>/dev/null | head -n1)
        if [[ -z $info ]] && ! systemctl list-unit-files --type=service "$unit" --no-legend 2>/dev/null | grep -q .; then
            if [[ $act == "stop-other" ]]; then
                continue                                    # nothing to stop
            elif [[ -n ${EXPLICIT[$db]+x} ]]; then
                echo "ERROR:   $db ($unit) does not exist on this system" >&2
                rc=1
            else
                echo "WARNING: $db ($unit) does not exist on this system - skipping" >&2
            fi
            continue
        fi
        read -r _ load active sub _ <<< "$info"

        # 2. Is it running?  systemctl status: 0 = running, 3 = not running
        systemctl status "$unit" --no-pager >/dev/null 2>&1; st=$?

        case "$act" in
            status)
                echo "===== $db ($unit): ${active:-inactive} (${sub:-dead}) ====="
                systemctl status "$unit" --no-pager --lines=5
                echo
                continue
                ;;
            start)
                if (( st == 0 )); then
                    echo "WARNING: $db ($unit) is already running - skipping start" >&2
                    continue
                fi
                echo "START:   $db ($unit)"
                $SUDO systemctl start "$unit" || { echo "ERROR:   failed to start $db" >&2; rc=1; }
                ;;
            stop|stop-other)
                if (( st != 0 )); then
                    [[ $act == "stop" ]] && echo "WARNING: $db ($unit) is not running - skipping stop" >&2
                    continue
                fi
                if [[ $act == "stop-other" ]]; then
                    echo "STOP:    $db ($unit) [not requested to start]"
                else
                    echo "STOP:    $db ($unit)"
                fi
                $SUDO systemctl stop "$unit" || { echo "ERROR:   failed to stop $db" >&2; rc=1; }
                ;;
            restart)
                if (( st != 0 )); then
                    echo "WARNING: $db ($unit) is not running - restart will start it" >&2
                fi
                echo "RESTART: $db ($unit)"
                $SUDO systemctl restart "$unit" || { echo "ERROR:   failed to restart $db" >&2; rc=1; }
                ;;
        esac

        # Report the resulting state from list-units
        read -r _ load active sub _ <<< \
            "$(systemctl list-units --all --type=service "$unit" --no-legend --plain 2>/dev/null | head -n1)"
        echo "         -> now ${active:-inactive} (${sub:-dead})"
    done

    return "$rc"
}

# Run only when executed directly (allows sourcing the function elsewhere)
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
    exit $?
fi
