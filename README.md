# Unifont for Windows

This project installs the standard GNU Unifont OpenType font for the current Windows user. It reads the current standard font link from the [official Unifont downloads page](https://unifoundry.com/unifont/index.html), so the installer does not need a hard-coded release number.

## Install

In Windows PowerShell 5.1 or later, download and run the installer from this repository's `main` branch with:

```powershell
irm https://raw.githubusercontent.com/chubbyhippo/unifont4win/refs/heads/main/install.ps1 | iex
```

Alternatively, run a local copy of the installer from this directory:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\install.ps1
```

The installer downloads the font over HTTPS from `unifoundry.com`, stores it in the current user's Windows Fonts directory, registers it for that user, and notifies Windows. Administrator privileges are not required. Existing font files are not overwritten if their contents differ from the official download.

## Tests

Run the installer tests with Pester:

```powershell
Invoke-Pester -Path .\tests\install.Tests.ps1
```