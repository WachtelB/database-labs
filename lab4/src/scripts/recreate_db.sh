#!/usr/bin/env bash
set -euo pipefail

scale=${1-1}
if (( $# > 1 )) || [[ ! "$scale" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Использование: %s [масштаб от 1]\n' "$0" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
if [[ ! -r CreateTable.sql || ! -r SeedData.sql ]]; then
    printf 'Проверьте наличие CreateTable.sql и SeedData.sql в корне проекта.\n' >&2
    exit 1
fi
python3 SeedData.py --help >/dev/null

export PGHOST="${PGHOST:-localhost}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-postgres}"
export PGCLIENTENCODING=UTF8

database=loyalty_lab4
psql_cmd=(psql -Xwq --set=ON_ERROR_STOP=1)
temporary_passfile=

read_password() {
    local login=$PGUSER password
    IFS= read -rs -p "Пароль PostgreSQL для $login: " password
    printf '\n' >&2

    temporary_passfile=$(mktemp "${TMPDIR:-/tmp}/loyalty-pgpass.XXXXXX")
    trap 'rm -f -- "$temporary_passfile"' EXIT
    login=${login//\\/\\\\}
    login=${login//:/\\:}
    password=${password//\\/\\\\}
    password=${password//:/\\:}
    printf '*:*:*:%s:%s\n' "$login" "$password" > "$temporary_passfile"
    unset PGPASSWORD
    export PGPASSFILE="$temporary_passfile"
}

check_connection() {
    local name=$1 output
    if output=$(LC_ALL=C "${psql_cmd[@]}" --dbname "$name" -Atc 'SELECT 1' 2>&1); then
        return 0
    fi
    if [[ -t 0 && -z "$temporary_passfile" ]] &&
       [[ "$output" == *'no password supplied'* || "$output" == *'password authentication failed'* ]]; then
        read_password
        "${psql_cmd[@]}" --dbname "$name" -Atc 'SELECT 1' >/dev/null
        return
    fi
    printf '%s\n' "$output" >&2
    return 1
}

check_connection postgres
roles_and_database=$("${psql_cmd[@]}" --dbname postgres --set=target_db="$database" -AtF ' ' <<'SQL'
SELECT rolsuper OR rolcreatedb, EXISTS (SELECT FROM pg_catalog.pg_database WHERE datname = :'target_db'),
       to_char(CURRENT_DATE, 'YYYY-MM-DD')
FROM pg_catalog.pg_roles
WHERE rolname = current_user;
SQL
)
read -r can_create database_exists snapshot <<< "$roles_and_database"
if [[ "$can_create" != t ]]; then
    printf 'Роль %s должна иметь право создавать базы данных.\n' "$PGUSER" >&2
    exit 1
fi
if [[ "$database_exists" == t ]]; then
    check_connection "$database"
fi

python3 SeedData.py --dbname postgres --scale "$scale" --as-of "$snapshot" --fill-missing >/dev/null

"${psql_cmd[@]}" --dbname postgres --set=target_db="$database" <<'SQL'
SET client_min_messages = warning;
DROP DATABASE IF EXISTS :"target_db" WITH (FORCE);
CREATE DATABASE :"target_db";
SQL

check_connection "$database"
"${psql_cmd[@]}" --dbname "$database" --single-transaction \
    --file CreateTable.sql --file SeedData.sql
python3 SeedData.py --dbname "$database" --scale "$scale" --as-of "$snapshot"
