# Artio's demo in one command, on Windows, in PowerShell:
#
#   irm https://downloads.xogtatech.com/demo.ps1 | iex
#
# (On a Mac, on Linux and in a WSL terminal: curl -fsSL https://downloads.xogtatech.com/demo.sh | sh)
#
#   1. What the demo needs: Docker, at work, with enough memory. It takes Docker Desktop
#      when that is here, or a WSL distribution that has Docker. With neither, it
#      offers to make a small Linux of its own in WSL, called artio-demo, with Docker's
#      free engine in it. It never installs Docker Desktop, whose licence larger companies
#      pay for. It asks before it installs or starts anything, and Windows asks for an
#      administrator itself where that takes one: only for WSL, when that is not here yet.
#   2. Ports: one that a program here already uses is replaced by a free one.
#   3. The demo, and its addresses.
#
# What it is allowed to do here: the demo runs a Docker of its own inside its container, so
# that container is started with --privileged, and the short one that starts it is given
# Docker's socket. Both amount to root in the Linux that Docker runs in: Docker Desktop's,
# or the WSL distribution. Both can reach the files of your Windows user; the demo uses
# none of them. If that is too much for this machine, use a virtual machine or a spare one.
# The image is named below by its SHA-256 digest, so what runs is the very image that
# passed the demo in CI, and a changed one is refused.
#
# To stop it, or to remove all of it, set the word first:
#   $env:ARTIO_DEMO='stop';   irm https://downloads.xogtatech.com/demo.ps1 | iex
#   $env:ARTIO_DEMO='remove'; irm https://downloads.xogtatech.com/demo.ps1 | iex
# In the same way 'all', or the demo's own options. $env:ARTIO_DEMO_YES='1' answers yes.

function Invoke-ArtioDemo {
    $repo = 'ghcr.io/xogtatech/artio-demo'
    # The same digest is in demo.sh; scripts/demo-pin.sh checks both, and sets a new one.
    $image = if ($env:ARTIO_DEMO_IMAGE) { $env:ARTIO_DEMO_IMAGE } else { "$repo@sha256:2c7206140b952c9f3b13c7de4b210d9e9865ed23435a74ed7ac4f5a724a9ab9b" }
    # demo.sh, run in WSL, has the digest itself; it is told only of an image that you chose.
    $chosen = if ($env:ARTIO_DEMO_IMAGE) { "ARTIO_DEMO_IMAGE=$image " } else { '' }
    $script = if ($env:ARTIO_DEMO_SCRIPT) { $env:ARTIO_DEMO_SCRIPT } else { 'https://downloads.xogtatech.com/demo.sh' }
    # Both go into a command line in WSL, as root there: an address and an image's name, and nothing else.
    if ($image -notmatch '^[A-Za-z0-9][A-Za-z0-9._/:@-]*\z') { Write-Host "Not the name of an image (ARTIO_DEMO_IMAGE): $image"; return }
    if ($script -notmatch '^(https://|http://(localhost|127\.0\.0\.1)[:/])[A-Za-z0-9._/:-]+\z') { Write-Host "Not an https address (ARTIO_DEMO_SCRIPT): $script"; return }
    $yes = $env:ARTIO_DEMO_YES -eq '1'
    $words = @(); if ($env:ARTIO_DEMO) { $words = @($env:ARTIO_DEMO -split '\s+' | Where-Object { $_ }) }
    $own = 'artio-demo'                       # the distribution this script makes, and removes
    $folder = Join-Path $env:LOCALAPPDATA 'artio-demo'   # and where all of it lies
    $sock = '/var/run/docker.sock:/var/run/docker.sock'
    $env:WSL_UTF8 = '1'                       # wsl.exe answers in UTF-16 otherwise
    foreach ($w in $words) { if ($w -notmatch '^[A-Za-z0-9,._=-]+$') { Write-Host "Not an option of the demo: $w"; return } }

    function Ask($question, $runs) {
        Write-Host ''; Write-Host "  $question"; Write-Host "  This runs:  $runs"
        if ($yes) { Write-Host '  yes (ARTIO_DEMO_YES)'; return $true }
        if ((Read-Host '  Go ahead? [y/N]') -match '^(y|yes)$') { return $true }
        Write-Host ''; Write-Host 'Nothing was changed. When it is there, run the same command again.'
        return $false
    }
    # A window from before Docker Desktop's installation does not know its command yet.
    $bin = Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin'
    if (-not (Get-Command docker -ErrorAction SilentlyContinue) -and (Test-Path $bin)) { $env:Path += ";$bin" }
    function DesktopAnswers {
        if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return $false }
        docker info 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }

    # wsl.exe of the WSL that is installed; the one in System32 may only offer to install it.
    $wsl = Join-Path $env:ProgramFiles 'WSL\wsl.exe'
    if (-not (Test-Path $wsl)) { $wsl = Join-Path $env:SystemRoot 'System32\wsl.exe' }
    # Without WSL that one answers --status at once. Asked anything else it waits, unseen, for a key to install it.
    function HasWsl {
        if (-not (Test-Path $wsl)) { return $false }
        & $wsl --status 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }
    # WSL's own machine needs this service of Windows, which is there after the restart that WSL's
    # installation asks for. Until then WSL says that all is well, and fails.
    function CanRunLinux { return ((HasWsl) -and [bool](Get-Service vmcompute -ErrorAction SilentlyContinue)) }
    function Distributions {
        if (-not (HasWsl)) { return @() }
        $l = & $wsl --list --quiet 2>$null
        if ($LASTEXITCODE -ne 0) { return @() }
        return @($l | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -and $_ -notlike 'docker-desktop*' })
    }
    function HasDocker($d) {
        & $wsl -d $d -u root -- sh -c 'docker info >/dev/null 2>&1' 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    }

    $desktop = DesktopAnswers
    $distro = $null
    if (-not $desktop) {
        $names = Distributions
        foreach ($d in (@($own) + $names | Select-Object -Unique)) { if ($names -contains $d -and (HasDocker $d)) { $distro = $d; break } }
    }

    if ($words.Count -gt 0 -and ($words[0] -eq 'stop' -or $words[0] -eq 'remove')) {
        if ($desktop) {
            # This script's image, and those that an earlier one of it brought.
            $here = @(if ($env:ARTIO_DEMO_IMAGE) { docker image inspect --format '{{.Id}}' $image 2>$null } else { docker images --no-trunc --format '{{.ID}}' $repo 2>$null | Sort-Object -Unique })
            if ($here.Count -eq 0) { Write-Host 'The demo is not here.'; return }
            docker run --rm --privileged -v $sock $here[0] $words[0]
            if ($LASTEXITCODE -ne 0) { return }
            if ($words[0] -eq 'remove') { foreach ($i in $here) { docker rmi $i 2>$null | Out-Null }; Write-Host 'Its image is removed as well. Docker itself stays.' }
        } elseif ($distro) {
            & $wsl -d $distro -u root -- sh -c "curl -fsSL $script | ${chosen}sh -s -- $($words[0])"
            if ($words[0] -eq 'remove' -and $distro -eq $own) {
                & $wsl --unregister $own | Out-Null
                if (Test-Path $folder) { Remove-Item -Recurse -Force $folder }
                Write-Host "The Linux that this script made for it, $own, is removed too. WSL itself stays."
            }
        } else { Write-Host 'The demo is not here.' }
        return
    }

    Write-Host "Artio's demo: a bank's data, protected before it reaches the lake."; Write-Host ''
    Write-Host '1. What the demo needs'
    $ram = [int]((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    if ($ram -lt 12) { Write-Host "`nThis computer has $ram GB of memory. The demo's Docker needs 8 of its own, beside Windows."; return }

    $app = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (-not $desktop -and -not $distro -and (Test-Path $app)) {
        Write-Host '  missing  Docker at work'
        if (-not (Ask 'Start Docker Desktop?' "`"$app`"")) { return }
        Start-Process $app
        Write-Host -NoNewline '  waiting for Docker'
        foreach ($i in 1..100) { if (DesktopAnswers) { $desktop = $true; break }; Write-Host -NoNewline '.'; Start-Sleep 3 }
        Write-Host ''
        if (-not $desktop) { Write-Host 'Docker does not answer yet. When it is at work, run the same command again.'; return }
    }

    if (-not $desktop -and -not $distro) {
        Write-Host '  missing  Docker'
        if (-not (CanRunLinux)) {
            if (-not (Ask 'Install WSL, Windows'' own way to run Linux? Windows asks for an administrator, and may have to start again after it.' 'wsl --install --no-distribution')) { return }
            $p = Start-Process -FilePath $wsl -ArgumentList '--install --no-distribution' -Verb RunAs -Wait -PassThru
            $installed = Join-Path $env:ProgramFiles 'WSL\wsl.exe'
            if (Test-Path $installed) { $wsl = $installed }
            if (-not (HasWsl)) { Write-Host "`nWSL was not installed (code $($p.ExitCode)). Where a company's rules forbid it, its administrators can; then run the same command again."; return }
            if (-not (CanRunLinux)) { Write-Host "`nWSL is installed, and works once Windows has started again. Do that, and then run the same command again."; return }
        }
        if (-not (Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { Write-Host "`nVirtualization is turned off on this computer. It is a setting of its firmware (BIOS): Intel VT-x, or AMD SVM. Turn it on, and run the same command again."; return }
        # WSL takes half of the memory unless this file says otherwise. Better known before the downloads than after.
        $config = Join-Path $env:USERPROFILE '.wslconfig'
        if ($ram -lt 15 -and -not ((Test-Path $config) -and (Select-String -Quiet -Path $config -Pattern '^\s*memory\s*='))) {
            Write-Host "`
WSL would take half of this computer's $ram GB of memory, and the demo needs 8. Put this into $config, run wsl --shutdown, and run the same command again:`
  [wsl2]`
  memory=9GB"
            return
        }
        if ((Distributions) -notcontains $own) {
            if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
                $url = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/20240423/ubuntu-noble-wsl-arm64-wsl.rootfs.tar.gz'
                $sum = 'fecec1d9b7b750c12c109edb49c13c1006f4a2efabb9b8bf341f11c4c9f2ef11'
            } else {
                $url = 'https://releases.ubuntu.com/noble/ubuntu-24.04.5-wsl-amd64.wsl'
                $sum = 'bb415d824822c4b878125729af451a5d18fb13d1cf5cbed9a7393ad64ac6039e'
            }
            $drive = Get-PSDrive -Name $env:LOCALAPPDATA.Substring(0, 1)
            if ($drive.Free / 1GB -lt 25) { Write-Host "`nThe demo needs 25 GB of free disk, and $($drive.Name): has $([int]($drive.Free / 1GB))."; return }
            if (-not (Ask "Make a small Linux for the demo, with Docker's free engine in it? No administrator is needed. It lies in one folder, and goes again with the word remove." "download Ubuntu 24.04 from ubuntu.com, and: wsl --import $own $folder; in it: apt-get install docker.io")) { return }
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            $file = Join-Path $folder 'ubuntu.wsl'
            Write-Host '  downloading Ubuntu, some 400 MB ...'
            $ProgressPreference = 'SilentlyContinue'   # with it Windows PowerShell takes many times longer
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            try { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file }
            catch { Write-Host "`nThis could not be downloaded: $url`n$($_.Exception.Message)"; return }
            if ((Get-FileHash -Algorithm SHA256 $file).Hash -ne $sum) {
                Remove-Item $file; Write-Host "`nWhat came from $url is not the file it should be. Something in between changed it, or it is damaged."; return
            }
            & $wsl --import $own $folder $file --version 2 | Out-Null
            $made = $LASTEXITCODE; Remove-Item $file
            if ($made -ne 0) { Write-Host "`nWSL could not make it. wsl --update can help; then run the same command again."; return }
        }
        $distro = $own
    }

    if ($desktop) {
        $gb = [int]([double](docker info --format '{{.MemTotal}}') / 1GB)
        if ($gb -lt 7) {
            Write-Host "`nDocker has $gb GB of memory, and the demo needs 8; 12 are better. Put this into $env:USERPROFILE\.wslconfig, run wsl --shutdown, start Docker Desktop, and run the same command again:`n  [wsl2]`n  memory=12GB"
            return
        }
        Write-Host "  ok       Docker Desktop, with $gb GB of memory"
        Write-Host ''; Write-Host '2. Ports, and 3. the demo. Its programs are downloaded first, about 1.6 GB.'
        Write-Host "  Its container runs with --privileged and is started through Docker's socket: root, where Docker runs."
        $taken = (Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty LocalPort | Sort-Object -Unique) -join ' '
        docker pull $image
        docker run --rm --privileged -v $sock -e "ARTIO_TAKEN=$taken" $image @words
        return
    }

    Write-Host "  ok       WSL, with the Linux called $distro"
    # Windows ends a distribution that none of its programs uses, and the demo with it. This
    # one, without a window, waits for the demo to come (an hour at most) and then for its end.
    # No $ in it: wsl.exe gives the line to a shell of its own first, which would read that as its own.
    Start-Process -WindowStyle Hidden -FilePath $wsl -ArgumentList "-d $distro -u root -- sh -c `"timeout 3600 sh -c 'until docker inspect artio-demo; do sleep 5; done' >/dev/null 2>&1 && docker wait artio-demo`"" | Out-Null
    # It was agreed to above, so the script in there does not ask again. root, as Docker in WSL is an administrator's.
    & $wsl -d $distro -u root -- sh -c "command -v curl >/dev/null || { apt-get update -qq && apt-get install -y -qq curl ca-certificates; } >/dev/null 2>&1; curl -fsSL $script | ARTIO_DEMO_FROM_WINDOWS=1 ${chosen}sh -s -- --yes $($words -join ' ')"
}

Invoke-ArtioDemo
