[CmdletBinding()]
param()

$script:UnifontIndexUrl = 'https://unifoundry.com/unifont/index.html'

function Get-UnifontOpenTypeDownloadUrl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PageHtml
    )

    $baseUri = [uri]$script:UnifontIndexUrl
    $hrefPattern = '(?i)\bhref\s*=\s*["''](?<href>[^"'']+\.otf)["'']'
    $fontPathPattern = '^/pub/unifont/unifont-(?<version>\d+(?:\.\d+)+)/font-builds/unifont-\k<version>\.otf$'
    $downloads = @()

    foreach ($match in [regex]::Matches($PageHtml, $hrefPattern)) {
        $href = [System.Net.WebUtility]::HtmlDecode($match.Groups['href'].Value)

        try {
            $downloadUri = [uri]::new($baseUri, $href)
        }
        catch {
            continue
        }

        if ($downloadUri.Scheme -ne 'https' -or
            $downloadUri.Host -ine 'unifoundry.com' -or
            -not $downloadUri.IsDefaultPort -or
            $downloadUri.UserInfo -or
            $downloadUri.Query -or
            $downloadUri.Fragment) {
            continue
        }

        $pathMatch = [regex]::Match($downloadUri.AbsolutePath, $fontPathPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $pathMatch.Success) {
            continue
        }

        $versionText = $pathMatch.Groups['version'].Value
        $downloads += [pscustomobject]@{
            Version = [version]$versionText
            VersionText = $versionText
            Url = $downloadUri.AbsoluteUri
        }
    }

    $download = $downloads | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $download) {
        throw 'The official Unifont page does not contain a valid standard OpenType download.'
    }

    return $download.Url
}

function Add-UnifontFontResource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FontPath
    )

    if (-not ('UnifontFontApi' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class UnifontFontApi
{
    [DllImport("gdi32.dll", EntryPoint = "AddFontResourceW", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int AddFontResource(string fileName);

    [DllImport("gdi32.dll", EntryPoint = "RemoveFontResourceW", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool RemoveFontResource(string fileName);

    [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW", SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr wParam, IntPtr lParam, uint flags, uint timeout, out UIntPtr result);
}
'@ -ErrorAction Stop | Out-Null
    }

    $loadedCount = [UnifontFontApi]::AddFontResource($FontPath)
    if ($loadedCount -le 0) {
        throw "Windows could not load the font file '$FontPath'."
    }

    return $true
}

function Notify-UnifontFontChange {
    [CmdletBinding()]
    param()

    if ('UnifontFontApi' -as [type]) {
        try {
            $result = [UIntPtr]::Zero
            [void][UnifontFontApi]::SendMessageTimeout([IntPtr]0xffff, 0x001D, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$result)
        }
        catch {
        }
    }
}

function Remove-UnifontFontResource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FontPath
    )

    if ('UnifontFontApi' -as [type]) {
        [void][UnifontFontApi]::RemoveFontResource($FontPath)
    }
}

function Register-UnifontFont {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Version,
        [Parameter(Mandatory = $true)]
        [string]$FontPath
    )

    $registryPath = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    $valueName = "GNU Unifont $Version (OpenType)"
    $registeredFont = Get-ItemProperty -Path $registryPath -Name $valueName -ErrorAction SilentlyContinue
    if ($registeredFont -and $registeredFont.$valueName -and $registeredFont.$valueName -ine $FontPath) {
        throw "A different font is already registered as '$valueName'; it was left unchanged."
    }

    New-Item -Path $registryPath -Force -ErrorAction Stop | Out-Null
    New-ItemProperty -Path $registryPath -Name $valueName -Value $FontPath -PropertyType String -Force -ErrorAction Stop | Out-Null
}

function Install-Unifont {
    [CmdletBinding()]
    param()

    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        throw 'The current user local application data directory is not available.'
    }
    if ([string]::IsNullOrWhiteSpace($env:TEMP)) {
        throw 'The current user temporary directory is not available.'
    }

    $pageResponse = Invoke-WebRequest -Uri $script:UnifontIndexUrl -UseBasicParsing -ErrorAction Stop
    $downloadUrl = Get-UnifontOpenTypeDownloadUrl -PageHtml $pageResponse.Content
    $downloadUri = [uri]$downloadUrl
    $pathMatch = [regex]::Match($downloadUri.AbsolutePath, '^/pub/unifont/unifont-(?<version>\d+(?:\.\d+)+)/font-builds/unifont-\k<version>\.otf$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $version = $pathMatch.Groups['version'].Value
    $fileName = "unifont-$version.otf"
    $fontsDirectory = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $fontPath = Join-Path $fontsDirectory $fileName
    $temporaryPath = Join-Path $env:TEMP "unifont-$([guid]::NewGuid().ToString('N')).otf"
    $createdFontFile = $false
    $fontResourceLoaded = $false
    $createdFontsDirectory = -not (Test-Path -LiteralPath $fontsDirectory -PathType Container)

    try {
        Invoke-WebRequest -Uri $downloadUrl -OutFile $temporaryPath -UseBasicParsing -ErrorAction Stop
        if (-not (Test-Path -LiteralPath $temporaryPath -PathType Leaf) -or (Get-Item -LiteralPath $temporaryPath).Length -le 0) {
            throw 'The Unifont download was empty or could not be saved.'
        }

        if ($createdFontsDirectory) {
            New-Item -ItemType Directory -Path $fontsDirectory -Force -ErrorAction Stop | Out-Null
        }

        if (Test-Path -LiteralPath $fontPath -PathType Leaf) {
            $existingHash = (Get-FileHash -LiteralPath $fontPath -Algorithm SHA256 -ErrorAction Stop).Hash
            $downloadHash = (Get-FileHash -LiteralPath $temporaryPath -Algorithm SHA256 -ErrorAction Stop).Hash
            if ($existingHash -ne $downloadHash) {
                throw "A different font already exists at '$fontPath'; it was left unchanged."
            }
        }
        else {
            Copy-Item -LiteralPath $temporaryPath -Destination $fontPath -ErrorAction Stop
            $createdFontFile = $true
        }

        if (-not (Add-UnifontFontResource -FontPath $fontPath)) {
            throw "Windows could not load the font file '$fontPath'."
        }
        $fontResourceLoaded = $true

        Register-UnifontFont -Version $version -FontPath $fontPath
        Notify-UnifontFontChange
        return "Installed GNU Unifont $version for the current user."
    }
    catch {
        if ($fontResourceLoaded) {
            try {
                Remove-UnifontFontResource -FontPath $fontPath
            }
            catch {
            }
        }
        if ($createdFontFile) {
            Remove-Item -LiteralPath $fontPath -Force -ErrorAction SilentlyContinue
        }
        if ($createdFontsDirectory -and (Test-Path -LiteralPath $fontsDirectory -PathType Container)) {
            $remainingFiles = Get-ChildItem -LiteralPath $fontsDirectory -Force -ErrorAction SilentlyContinue
            if (-not $remainingFiles) {
                Remove-Item -LiteralPath $fontsDirectory -Force -ErrorAction SilentlyContinue
            }
        }
        throw
    }
    finally {
        Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
    }
}

if ($MyInvocation.InvocationName -ne '.' -or
    $MyInvocation.MyCommand.CommandType -eq [System.Management.Automation.CommandTypes]::Script) {
    Install-Unifont
}