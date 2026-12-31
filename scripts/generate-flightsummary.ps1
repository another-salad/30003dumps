# Generates yesterdays report and saves it as a clixml, saving you the time and ram usage as these are big boi CSVs.
# Designed to be run by a cron-like-thing.
param(
    [Parameter(Mandatory)]$CsvDir, # the directory where the CSV files are created
    [Parameter(Mandatory)]$OutDir # will create a 'summaries' sub directory within it
)

# assuming a git checkout of the repo for now, soz.
import-module $PSScriptRoot\..\30003dumps\30003dumps.psd1 -Force

$outdir = join-path $outDir "summaries"
if (!(test-path $outdir)) {
    new-item -Path $outdir -ItemType Directory
}
$yesterday = (get-date).AddDays(-1).ToShortDateString().Replace("/",".")
import-csv -Path (join-path $CsvDir "$yesterday.csv") | get-FlightSummary | Export-Clixml -Path (Join-Path $outdir "$yesterday.clixml") -Force
