# Creates the fixed signing key of the Android APK and stores it as GitHub
# Actions secrets (ADR-0009, docs/DEPLOY.md section 10).
#
# Only the maintainer runs it, never an AI agent or a workflow. It works in
# Windows PowerShell 5.1 and needs only the GitHub CLI, already signed in:
#   powershell -ExecutionPolicy Bypass -File scripts\new-android-signing-key.ps1
#
# It never shows the key or its password, and never replaces an existing key.
# If the backup already exists, it only sends that same key to GitHub again.

#Requires -PSEdition Desktop

param([string]$Repo = 'juanmasvc-source/biogrid')

$ErrorActionPreference = 'Stop'

# Outside the repository, and outside Documents, which OneDrive may copy.
$folder = Join-Path $env:USERPROFILE 'biogrid-signing-key'
$keyFile = Join-Path $folder 'biogrid-signing-key.p12'
$passwordFile = Join-Path $folder 'password.txt'

$keystoreSecret = 'ANDROID_KEYSTORE_BASE64'
$passwordSecret = 'ANDROID_KEYSTORE_PASSWORD'
$fingerprintVariable = 'ANDROID_SIGNING_CERT_SHA256'

function Stop-WithMessage([string]$Message) {
    Write-Host ''
    Write-Host "STOPPED: $Message" -ForegroundColor Red
    exit 1
}

# CreateNew fails if the file exists, so nothing is ever overwritten.
function Write-NewFile([string]$Path, [byte[]]$Bytes) {
    $stream = New-Object IO.FileStream($Path, [IO.FileMode]::CreateNew)
    try { $stream.Write($Bytes, 0, $Bytes.Length) } finally { $stream.Dispose() }
}

# The value travels through standard input, never as a visible argument.
# With a UTF-8 console, Windows PowerShell would add a byte order mark to it and
# corrupt the secret, so the encoding is ASCII while it is sent.
function Send-ToGitHub([string]$Kind, [string]$Name, [string]$Value) {
    $OutputEncoding = [Text.Encoding]::ASCII
    $consoleEncoding = [Console]::InputEncoding
    [Console]::InputEncoding = [Text.Encoding]::ASCII
    try { $Value | & gh $Kind set $Name --repo $Repo | Out-Null }
    finally { [Console]::InputEncoding = $consoleEncoding }
    if ($LASTEXITCODE -ne 0) {
        Stop-WithMessage "GitHub did not accept $Name. The key is safe in $folder. Run this script again to retry."
    }
}

# 1. GitHub, before creating anything.
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Stop-WithMessage 'GitHub CLI (gh) was not found.'
}
$secretsJson = & gh secret list --repo $Repo --json name
if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'Could not read the secret names. Run: gh auth login' }
$variablesJson = & gh variable list --repo $Repo --json 'name,value'
if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'Could not read the variables. Run: gh auth login' }

$secretNames = @(($secretsJson | ConvertFrom-Json) | ForEach-Object { $_.name })
$gitHubHasKey = ($secretNames -contains $keystoreSecret) -or ($secretNames -contains $passwordSecret)
$gitHubFingerprint = ($variablesJson | ConvertFrom-Json) |
    ForEach-Object { $_ } |
    Where-Object { $_.name -eq $fingerprintVariable } |
    ForEach-Object { $_.value }

# 2. The key: the one in the backup, or a new one if there is none anywhere.
if (Test-Path -LiteralPath $folder) {
    if (-not ((Test-Path -LiteralPath $keyFile) -and (Test-Path -LiteralPath $passwordFile))) {
        Stop-WithMessage "$folder exists but is incomplete. Nothing was changed. Check it, and rename it if it is of no use."
    }
    Write-Host "A key already exists in $folder. It will be used as it is."
}
else {
    if ($gitHubHasKey) {
        Stop-WithMessage "GitHub already has a signing key, but there is no backup in $folder. Copy your backup there. A new key would stop every installed app from updating."
    }

    Write-Host 'Creating the key...'
    $random = New-Object byte[] 32
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    $generator.GetBytes($random)
    $password = -join ($random | ForEach-Object { $_.ToString('x2') })

    $rsa = New-Object Security.Cryptography.RSACng 4096
    $request = New-Object Security.Cryptography.X509Certificates.CertificateRequest(
        'CN=BioGrid', $rsa,
        [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $now = [DateTimeOffset]::UtcNow
    # 10,000 days, about 27 years: an app cannot change its key later.
    $newCertificate = $request.CreateSelfSigned($now.AddDays(-1), $now.AddDays(10000))
    $keyBytes = $newCertificate.Export('Pfx', $password)

    # Only this Windows user can open the folder.
    New-Item -ItemType Directory -Path $folder | Out-Null
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
        [Security.Principal.WindowsIdentity]::GetCurrent().User,
        'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
    [IO.Directory]::SetAccessControl($folder, $acl)

    Write-NewFile $passwordFile ([Text.Encoding]::ASCII.GetBytes($password))
    Write-NewFile $keyFile $keyBytes
}

# 3. Open the backup from disk, to prove that it works before using it.
$password = [IO.File]::ReadAllText($passwordFile).Trim()
$keyBytes = [IO.File]::ReadAllBytes($keyFile)
try {
    $certificate = New-Object Security.Cryptography.X509Certificates.X509Certificate2(
        $keyBytes, $password, 'EphemeralKeySet')
}
catch {
    Stop-WithMessage "The key in $folder does not open with its password. Nothing was sent to GitHub."
}
if (-not $certificate.HasPrivateKey) {
    Stop-WithMessage "The file in $folder has no private key. Nothing was sent to GitHub."
}
$hash = [Security.Cryptography.SHA256]::Create().ComputeHash($certificate.RawData)
$fingerprint = -join ($hash | ForEach-Object { $_.ToString('x2') })

if ($gitHubHasKey -and ($gitHubFingerprint -ne $fingerprint)) {
    Stop-WithMessage "GitHub has a different key from the one in $folder. Nothing was changed. Find out which one signed the installed apps (docs/DEPLOY.md, section 10)."
}

# 4. GitHub. The fingerprint is public: it is inside every APK.
Write-Host "Sending the key to the Actions secrets of $Repo..."
Send-ToGitHub 'variable' $fingerprintVariable $fingerprint
Send-ToGitHub 'secret' $passwordSecret $password
Send-ToGitHub 'secret' $keystoreSecret ([Convert]::ToBase64String($keyBytes))

Write-Host ''
Write-Host 'DONE. The key is in GitHub and in this backup folder:' -ForegroundColor Green
Write-Host "  $folder"
Write-Host 'Certificate fingerprint (SHA-256, public):'
Write-Host "  $fingerprint"
Write-Host ''
Write-Host 'Now copy the WHOLE folder to a USB drive and keep it somewhere safe.'
Write-Host 'Never send its files by chat or email, and never put them in the repository.'
