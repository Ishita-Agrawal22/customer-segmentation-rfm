"""Convert the UCI workbook to CSV and copy it into raw.lines unchanged."""
import subprocess
from pathlib import Path

from python_calamine import CalamineWorkbook

ROOT = Path(__file__).parent
CSV = ROOT / "data" / "lines.csv"

if not CSV.exists():
    import csv

    book = CalamineWorkbook.from_path(ROOT / "data" / "online_retail_II.xlsx")
    tmp = CSV.with_suffix(".tmp")
    with open(tmp, "w", newline="", encoding="utf-8") as f:
        out = csv.writer(f)
        for sheet, name in enumerate(book.sheet_names, start=1):
            for row in book.get_sheet_by_name(name).to_python()[1:]:
                # Excel stores ids as numbers, so 536365 arrives as 536365.0
                out.writerow([sheet] + [int(v) if isinstance(v, float) and v.is_integer() else v for v in row])
    tmp.rename(CSV)

subprocess.run(
    ["psql", "-v", "ON_ERROR_STOP=1", "-qc",
     f"\\copy raw.lines from '{CSV}' with (format csv, force_null (description, customer_id))"],
    check=True,
)
