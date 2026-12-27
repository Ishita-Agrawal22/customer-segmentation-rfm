#!/usr/bin/env bash
# Downloads the data, builds the PostgreSQL model and writes the results to output/.
# Connection comes from the usual PG variables (PGHOST, PGUSER, PGPASSWORD, PGDATABASE).
set -euo pipefail
cd "$(dirname "$0")"
export PGDATABASE="${PGDATABASE:-retail}" PGOPTIONS="-c client_min_messages=warning"

mkdir -p data
if [ ! -s data/online_retail_II.xlsx ]; then
  curl -fL -o data/source.zip "https://archive.ics.uci.edu/static/public/502/online+retail+ii.zip"
  unzip -o data/source.zip online_retail_II.xlsx -d data
fi

psql -v ON_ERROR_STOP=1 -qf sql/01_schema.sql
python3 load.py
for f in sql/02_model.sql sql/03_analysis.sql sql/04_checks.sql; do
  psql -v ON_ERROR_STOP=1 -qf "$f"
done
python3 build.py
