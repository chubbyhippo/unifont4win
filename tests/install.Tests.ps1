. (Join-Path $PSScriptRoot '..\install.ps1')

$script:UnifontIndexUrl = 'https://unifoundry.com/unifont/index.html'
$script:UnifontPageHtml = @'
<a href="/pub/unifont/unifont-18.0.01/font-builds/unifont-18.0.01.otf">Standard</a>
<a href="/pub/unifont/unifont-18.0.02/font-builds/unifont-18.0.02.otf">Standard</a>
<a href="/pub/unifont/unifont-18.0.02/font-builds/unifont_jp-18.0.02.otf">Japanese</a>
'@
$script:OriginalLocalAppData = $env:LOCALAPPDATA
$script:OriginalTemp = $env:TEMP

Describe 'Get-UnifontOpenTypeDownloadUrl' {
    It 'selects the newest standard OpenType download from the official host' {
        Get-UnifontOpenTypeDownloadUrl -PageHtml $script:UnifontPageHtml |
            Should Be 'https://unifoundry.com/pub/unifont/unifont-18.0.02/font-builds/unifont-18.0.02.otf'
    }

    It 'rejects links that do not match the official standard font path' {
        $untrustedPage = '<a href="https://unifoundry.com.evil.example/pub/unifont/unifont-99.0.0/font-builds/unifont-99.0.0.otf">Download</a>'

        { Get-UnifontOpenTypeDownloadUrl -PageHtml $untrustedPage } | Should Throw
    }
}

Describe 'Install-Unifont' {
    BeforeEach {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $env:LOCALAPPDATA = Join-Path $testRoot 'local'
        $env:TEMP = Join-Path $testRoot 'temp'
        New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $env:TEMP -Force | Out-Null

        Mock Invoke-WebRequest {
            if ($Uri -eq $script:UnifontIndexUrl) {
                return [pscustomobject]@{ Content = $script:UnifontPageHtml }
            }

            [System.IO.File]::WriteAllBytes($OutFile, [byte[]](1, 2, 3, 4))
        }
        Mock Add-UnifontFontResource { return $true }
        Mock Notify-UnifontFontChange { }
        Mock Remove-UnifontFontResource { }
        Mock Register-UnifontFont { }
    }

    AfterAll {
        $env:LOCALAPPDATA = $script:OriginalLocalAppData
        $env:TEMP = $script:OriginalTemp
    }

    It 'downloads, loads, and registers the versioned font for the current user' {
        Install-Unifont | Should Be 'Installed GNU Unifont 18.0.02 for the current user.'

        $fontPath = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts\unifont-18.0.02.otf'
        Test-Path $fontPath | Should Be $true
        Assert-MockCalled Add-UnifontFontResource -Times 1 -Exactly -Scope It -ParameterFilter { $FontPath -eq $fontPath }
        Assert-MockCalled Register-UnifontFont -Times 1 -Exactly -Scope It -ParameterFilter { $FontPath -eq $fontPath -and $Version -eq '18.0.02' }
        Assert-MockCalled Notify-UnifontFontChange -Times 1 -Exactly -Scope It
    }

    It 'runs the installer when evaluated as a script expression' {
        $installerPath = Join-Path $PSScriptRoot '..\install.ps1'
        $installerScript = Get-Content -LiteralPath $installerPath -Raw
        $originalLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = ''
        $errorMessage = $null

        try {
            $installerScript | Invoke-Expression
        }
        catch {
            $errorMessage = $_.Exception.Message
        }
        finally {
            $env:LOCALAPPDATA = $originalLocalAppData
        }

        $errorMessage | Should Be 'The current user local application data directory is not available.'
    }

    It 'does not run the installer when dot-sourced' {
        $installerPath = Join-Path $PSScriptRoot '..\install.ps1'
        $originalLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = ''

        try {
            & { . $installerPath }
        }
        finally {
            $env:LOCALAPPDATA = $originalLocalAppData
        }
    }

    It 'is safe to run repeatedly without replacing the same installed font' {
        Install-Unifont | Out-Null
        $fontPath = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts\unifont-18.0.02.otf'
        $originalHash = (Get-FileHash $fontPath).Hash

        Install-Unifont | Out-Null

        (Get-FileHash $fontPath).Hash | Should Be $originalHash
        Assert-MockCalled Register-UnifontFont -Times 2 -Exactly -Scope It
        Assert-MockCalled Notify-UnifontFontChange -Times 2 -Exactly -Scope It
    }

    It 'does not modify the fonts folder when the download fails' {
        Mock Invoke-WebRequest {
            if ($Uri -eq $script:UnifontIndexUrl) {
                return [pscustomobject]@{ Content = $script:UnifontPageHtml }
            }

            throw 'Download failed'
        }

        { Install-Unifont } | Should Throw
        Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts') | Should Be $false
        Assert-MockCalled Register-UnifontFont -Times 0 -Exactly -Scope It
    }

    It 'removes a newly copied font and does not register it when Windows rejects it' {
        Mock Add-UnifontFontResource { throw 'Invalid font' }

        { Install-Unifont } | Should Throw

        Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts\unifont-18.0.02.otf') | Should Be $false
        Assert-MockCalled Register-UnifontFont -Times 0 -Exactly -Scope It
    }

    It 'preserves a conflicting same-version font file' {
        $fontsDirectory = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
        New-Item -ItemType Directory -Path $fontsDirectory -Force | Out-Null
        $fontPath = Join-Path $fontsDirectory 'unifont-18.0.02.otf'
        [System.IO.File]::WriteAllBytes($fontPath, [byte[]](9, 8, 7, 6))
        $originalHash = (Get-FileHash $fontPath).Hash

        { Install-Unifont } | Should Throw

        (Get-FileHash $fontPath).Hash | Should Be $originalHash
        Assert-MockCalled Add-UnifontFontResource -Times 0 -Exactly -Scope It
        Assert-MockCalled Register-UnifontFont -Times 0 -Exactly -Scope It
    }

    It 'removes the loaded font and its new file when registration fails' {
        Mock Register-UnifontFont { throw 'Registry unavailable' }

        { Install-Unifont } | Should Throw

        Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts\unifont-18.0.02.otf') | Should Be $false
        Assert-MockCalled Remove-UnifontFontResource -Times 1 -Exactly -Scope It
        Assert-MockCalled Notify-UnifontFontChange -Times 0 -Exactly -Scope It
    }
}