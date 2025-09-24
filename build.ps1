param ( [switch] $NoVerify, [switch] $NoExtract )

# Escalate any statement-terminating error to a script-terminating one.
trap { break }

. (join-path $PSScriptRoot util.ps1)

function Assemble( $srcPath, $objPath )
{
	write-host "Assembling $srcPath"
	ca65 $srcPath -o $objPath --bin-include-dir .\bin

	$passed = $LastExitCode -eq 0
	$script:assemblyPassed = $script:assemblyPassed -and $passed

	if ( !$passed ) { write-host "" }
}

function CompareBinaryFiles( $left, $right )
{
	write-host "Comparing $left and $right"
	return CompareFiles $left $right
}

function CheckRequirements()
{
	$message = "Missing external. Ensure the following are available: "

	# Check for ca65 and ld65 in PATH first
	$ca65Found = $false
	$ld65Found = $false
	
	try {
		get-command ca65 -ErrorAction Stop > $null 2>&1
		$ca65Found = $true
	} catch { }
	
	try {
		get-command ld65 -ErrorAction Stop > $null 2>&1
		$ld65Found = $true
	} catch { }
	
	# If not found in PATH, check the ext directory as fallback
	if ( !$ca65Found )
	{
		try {
			get-command ext\ca65 -ErrorAction Stop > $null 2>&1
			$ca65Found = $true
			# Set flag to use local version
			$script:useLocalCa65 = $true
		} catch { }
	}
	
	if ( !$ld65Found )
	{
		try {
			get-command ext\ld65 -ErrorAction Stop > $null 2>&1
			$ld65Found = $true
			# Set flag to use local version
			$script:useLocalLd65 = $true
		} catch { }
	}

	if ( !$ca65Found -or !$ld65Found )
	{
		throw ($message + "ca65.exe and ld65.exe (either in PATH or in ext directory)")
	}

	if ( !$NoVerify -and !(test-path ext\Original.nes) )
	{
		throw ($message + "Original.nes in ext directory")
	}
}

function Get-Ca65Command()
{
	if ( $script:useLocalCa65 )
	{
		return ".\ext\ca65"
	}
	else
	{
		return "ca65"
	}
}

function Get-Ld65Command()
{
	if ( $script:useLocalLd65 )
	{
		return ".\ext\ld65"
	}
	else
	{
		return "ld65"
	}
}

function ExtractBins()
{
	$romPath = resolve-path .\ext\Original.nes
	$binXmlPath = resolve-path .\src\bins.xml
	$binRootPath = resolve-path .\bin

	$xml = new-object Xml
	$xml.Load( $binXmlPath )

	$image = [IO.File]::ReadAllBytes( $romPath )

	foreach ( $bin in $xml.Binaries.Binary )
	{
		$binPath = join-path $binRootPath $bin.FileName
		$binDir = split-path $binPath
		mkdir $binDir -ErrorAction ignore > $null

		$offset = [int] $bin.Offset + 16

		$buf = new-object byte[] $bin.Length
		[Array]::Copy( $image, $offset, $buf, 0, $bin.Length )

		[IO.File]::WriteAllBytes( $binPath, $buf )
	}
}

function Assemble( $srcPath, $objPath )
{
	write-host "Assembling $srcPath"
	$ca65 = Get-Ca65Command
	& $ca65 $srcPath -o $objPath --bin-include-dir .\bin

	$passed = $LastExitCode -eq 0
	$script:assemblyPassed = $script:assemblyPassed -and $passed

	if ( !$passed ) { write-host "" }
}

# Initialize flags for local tool usage
$script:useLocalCa65 = $false
$script:useLocalLd65 = $false

CheckRequirements

mkdir obj -ErrorAction ignore > $null
mkdir bin -ErrorAction ignore > $null

if ( !$NoExtract )
{
	ExtractBins
}

$srcPaths = @()
$objPaths = @()

foreach ( $file in (dir src\*.asm) )
{
	$base = [IO.Path]::GetFileNameWithoutExtension( $file )

	$srcPaths += "src\$base.asm"
	$objPaths += "obj\$base.o"
}

$assemblyPassed = $true

foreach ( $i in 0..($srcPaths.length-1) )
{
	Assemble $srcPaths[$i] $objPaths[$i]
}

if ( !$assemblyPassed )
{
	exit
}

echo "Linking"
$ld65 = Get-Ld65Command
& $ld65 -o bin\Z.bin -C src\Z.cfg $objPaths
if ( $LastExitCode -ne 0 ) { exit }

echo "Combining raw ROM with NES header"
JoinFiles bin\Z.nes -in OriginalNesHeader.bin, bin\Z.bin

if ( !$NoVerify )
{
	if ( CompareBinaryFiles bin\Z.nes ext\Original.nes )
	{
		echo "ROM image is OK"
	}
	else
	{
		echo "ROM image mismatch"
	}
}