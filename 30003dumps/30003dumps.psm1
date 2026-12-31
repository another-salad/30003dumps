$script:DefaultOutputDirectory = join-path $env:HOME "30003dumpsoutput"

enum SBSMessageType{
    SEL
    ID
    AIR
    STA
    CLK
    MSG
}

enum TransmissionType {
    OMITTED
    ES_IDENT_AND_CATEGORY = 1
    ES_SURFACE_POS        = 2
    ES_AIRBORNE_POS       = 3
    ES_AIRBORNE_VEL       = 4
    SURVEILLANCE_ALT      = 5
    SURVEILLANCE_ID       = 6
    AIR_TO_AIR            = 7
    ALL_CALL_REPLY        = 8
}

<#
.DESCRIPTION
Returns the naming convention of the dated files we generate
.EXAMPLE
(get-date).addDays(-1) | ConvertTo-DateFileName
#>
function ConvertTo-DateFileName {
    param(
        [Parameter(Mandatory, ValueFromPipeline)][DateTime]$date
    )
    process {
        # I know this seems a little stupid but I keep on needing this logic in other places, best to have it
        # somewhere once, right?
        $date.ToShortDateString().Replace("/",".")
    }

}

function ConvertTo-Int {
    [CmdletBinding()]
    param($Value)
    $number = 0
    if ([int]::TryParse($Value, [ref] $number)) {
        $number
    }
}

function ConvertTo-Double {
    [CmdletBinding()]
    param($Value)
    $number = 0.0
    if ([double]::TryParse($Value, [ref] $number)) {
        $number
    }
}


function ConvertFrom-SbsMessage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [string]$Line
    )
    process {
        $fields = $Line.Split([char]',')
        $MessageType = [SBSMessageType]::MSG 
        if ([SBSMessageType]::TryParse($fields[0], [ref]$MessageType)) {
            $TransmissionType = [TransmissionType]::OMITTED
            [TransmissionType]::TryParse($fields[1], [ref]$TransmissionType) | out-null
            [pscustomobject]@{
                MessageType      = $MessageType
                TransmissionType = $TransmissionType
                SessionId        = ConvertTo-Int $fields[2]
                AircraftId       = ConvertTo-Int $fields[3]
                HexIdent         = $fields[4]
                FlightId         = ConvertTo-Int $fields[5]
                # marry into datatime objects
                GeneratedDate    = [DateOnly]$fields[6]
                # Seonds matter, casting to a string is _fine_ here, as users will be pulling this from a CSV for interactive use
                # If they do raw dog, getting an object back is easy. I can deal with this better if the time ever comes.
                GeneratedTime    = ([TimeOnly]$fields[7]).ToLongTimeString()
                LoggedDate       = [DateOnly]$fields[8]
                LoggedTime       = ([TimeOnly]$fields[9]).ToLongTimeString()
                # For STA, the callsign field is used for status, values can be:
                # PL (Position Lost), SL (Signal Lost), RM (Remove), AD (Delete) and OK (used to reset time-outs if aircraft returns into cover).
                CallSign         = $fields[10]
                Altitude         = ConvertTo-Int $fields[11]
                GroundSpeed      = ConvertTo-Double $fields[12]
                Track            = ConvertTo-Double $fields[13]
                Latitude         = ConvertTo-Double $fields[14]
                Longitude        = ConvertTo-Double $fields[15]
                VerticalRate     = ConvertTo-Int $fields[16]
                Squawk           = $fields[17]
                Alert            = ConvertTo-Int $fields[18]
                Emergency        = ConvertTo-Int $fields[19]
                Spi              = ConvertTo-Int $fields[20]
                OnGround         = ConvertTo-Int $fields[21]
            }
        }
    }
}

# old ideas
# function New-SbsSession {
#     [CmdletBinding()]
#     param(
#         [Parameter(Mandatory)]
#         [string] $Endpoint,
#         [int] $Port = 30003
#     )
#     $script:Client = [System.Net.Sockets.TcpClient]::new()
#     $script:Client.Connect($Endpoint, $Port)
#     $script:StreamReader = [System.IO.StreamReader]::new($client.GetStream(), [System.Text.Encoding]::ASCII)
# }

# function Close-SbsSession {
#     $script:StreamReader.Dispose()
#     $script:Client.Dispose()
# }

# function Receive-SbsMessage {
#     $script:StreamReader.ReadLine() | ConvertFrom-SbsMessage
# }

function Read-SbsStream {
    [CmdletBinding()]
    param(
        [string]$Endpoint,
        [int]$Port = 30003
    )
    $client = [System.Net.Sockets.TcpClient]::new()
    $reader = $null
    try {
        $client.Connect($Endpoint, $Port)
        $reader = [System.IO.StreamReader]::new($client.GetStream(), [System.Text.Encoding]::ASCII)
        while ($null -ne ($line = $reader.ReadLine())) {
            $line
        }
    }
    finally {
        if ($reader) { $reader.Dispose() }
        $client.Dispose()
    }
}

function Start-SbsStream {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Endpoint,
        [int]$Port = 30003
    )

    Start-ThreadJob -ArgumentList $Endpoint, $Port, ${function:Read-SbsStream} -ScriptBlock {
        param($Endpoint, $Port, $sbsfunc)
        & $sbsfunc $Endpoint $Port
    }
}

function start-sbsStreamCollection {
    # If I have to have _another_ param block with endpoint and port in I'll make a connection object/_session_ to pass around
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Endpoint,
        [int]$Port = 30003,
        [string]$OutDir = $Script:DefaultOutputDirectory
    )
    if (!(test-path $OutDir)) {
        new-item -ItemType Directory -Path $OutDir
    }
    Start-ThreadJob -ArgumentList $Endpoint, $Port, ${function:Read-SbsStream}, ${function:ConvertFrom-SbsMessage}, ${function:ConvertTo-DateFileName}, $OutDir -ScriptBlock {
        param($Endpoint, $Port, $sbsstreamfunc, $sbsmessagefunc, $sbsfilenamefunc ,$outDir)
        & $sbsstreamfunc $Endpoint $Port | % {
            # Annoying to do within the loop, as its _expensive_, however we want automatic date roll over, so where else can we put it?
            & $sbsmessagefunc $_ | export-csv -Path (Join-Path $outDir "$(& $sbsfilenamefunc -Date (get-date)).csv") -Append
        }
    }


}

function Receive-SbsStream {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [System.Management.Automation.Job]$Job
    )

    process {
        Receive-Job -Job $Job | ConvertFrom-SbsMessage
    }
}

function Stop-SbsStream {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.Job]$Job
    )
    Stop-Job -Job $Job
    Remove-Job -Job $Job
}

<#
.EXAMPLE
Import-Csv -Path /home/SOMEUSER/30003dumpsoutput/29.12.2026.csv | get-FlightSummary | Sort-Object -Property fastestgroundspeed | Format-Table -AutoSize
#>
function Get-FlightSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [psobject]$CsvRow
    )

    begin {
        # I thought about doing this all in an end block and using $output, but I think I'd still
        # need to append to $Variable in that instance as I'm updating values like lastseen as I
        # process each row. Maybe my brain is still asleep.
        # I'll _unroll_ the hashtable in the return data as its unnessecary, keeping it as a hashtable
        # internally so it isn't dog slow to do look ups (maybe).
        $flights = @{}
    }

    process {
        $hexIdent = $CsvRow.HexIdent
        # Should never be, but covering our butts
        if (!$hexIdent) {
            return
        }

        if (-not $flights.ContainsKey($hexIdent)) {
            $flights[$hexIdent] = [pscustomobject]@{
                HexIdent           = $hexIdent
                # Easier assignments later
                FirstSeen          = $null
                LastSeen           = $null
                CallSign           = $null
                FastestGroundSpeed = $null
                HighestAltitude    = $null
                LowestAltitude     = $null
            }
        }
        $flight = $flights[$hexIdent]

        $date = [DateOnly]::MinValue
        $time = [TimeOnly]::MinValue
        $dateParsed = [DateOnly]::TryParse($CsvRow.GeneratedDate, [ref]$date)
        $timeParsed = [TimeOnly]::TryParse($CsvRow.GeneratedTime, [ref]$time)
        
        # A lot of the below value assignment and checking could likely be nicer, it'll do for now but
        # I should revist when my brain is being a brain.

        # Grouping both date and time together as that is normal. SBS messages have date and time in seperate fields
        if ($dateParsed -and $timeParsed) {
            $seenAt = $date.ToDateTime($time)
            if ($null -eq $flight.FirstSeen -or $seenAt -lt $flight.FirstSeen) {
                $flight.FirstSeen = $seenAt
            }
            if ($null -eq $flight.LastSeen -or $seenAt -gt $flight.LastSeen) {
                $flight.LastSeen = $seenAt
            }
        }

        # Avoid $null callsigns from blatting over the top of an existing entry
        # STA message type reuses the callsign property, look at ConvertFrom-SbsMessage for more info
        if ($CsvRow.MessageType -ne [SBSMessageType]::STA -and $CsvRow.CallSign -and !($flight.CallSign)) {
            $flight.CallSign = $CsvRow.CallSign
        }

        $groundSpeed = ConvertTo-Double $CsvRow.GroundSpeed
        if ($null -ne $groundSpeed -and ($null -eq $flight.FastestGroundSpeed -or $groundSpeed -gt $flight.FastestGroundSpeed)) {
            $flight.FastestGroundSpeed = $groundSpeed
        }
        $altitude = ConvertTo-Int $CsvRow.Altitude
        # I'm seeing SURVEILLANCE_ID messages with an onground value of 0 as well as a altitude of 0. Now, I'm not seeing
        # loads of crashed planes around me, so I'm going to assume this message type is reusing this property. I am 
        # struggling to see any info confirming this online though. For now I'll check if on ground is !0 too.
        if ($null -ne $altitude -and !($altitude -eq 0 -and $csvRow.OnGround -eq 0)) {
            if ($null -eq $flight.HighestAltitude -or $altitude -gt $flight.HighestAltitude) {
                $flight.HighestAltitude = $altitude
            }
            if ($null -eq $flight.LowestAltitude -or $altitude -lt $flight.LowestAltitude) {
                $flight.LowestAltitude = $altitude
            }
        }
    }

    end {
        $flights.Values
    }
}
