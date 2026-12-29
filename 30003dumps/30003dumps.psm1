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
    Start-ThreadJob -ArgumentList $Endpoint, $Port, ${function:Read-SbsStream}, ${function:ConvertFrom-SbsMessage}, $OutDir -ScriptBlock {
        param($Endpoint, $Port, $sbsstreamfunc, $sbsmessagefunc, $outDir)
        & $sbsstreamfunc $Endpoint $Port | % {
            # Annoying to do within the loop, as its _expensive_, however we want automatic date roll over, so where else can we put it?
            & $sbsmessagefunc $_ | export-csv -Path (Join-Path $outDir "$((Get-Date).ToShortDateString().Replace("/",".")).csv") -Append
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
