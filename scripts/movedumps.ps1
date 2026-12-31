# Thin wrapper around rsync, in short this moves all but todays CSV file (as its being written to) off disk to
# colder storage X. These CSVs can get quite chunky, so having them sitting around on a 'hot' disk is probably not
# what you want.
param(
    [Parameter(Mandatory)]$CsvDir, # the directory where the CSV files are created
    [Parameter(Mandatory)]$OutDir
)

# again, assuming git checkout, soz
import-module $PSScriptRoot\..\30003dumps\30003dumps.psd1 -Force
$todaysfile = "$(get-date | ConvertTo-DateFileName).csv" # doesn't need to be a variable, but it will jog my memory later when I forget all this.
rsync -av --remove-source-files --no-group --no-perms "--exclude=$todaysfile" "$CsvDir/" "$outDir/"