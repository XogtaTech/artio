#!/bin/sh
# Artio's demo in one command, on a Mac, on Linux and in WSL 2:
#
#   curl -fsSL https://downloads.xogtatech.com/demo.sh | sh
#
# (Windows, in PowerShell: irm https://downloads.xogtatech.com/demo.ps1 | iex)
#
#   1. What the demo needs: something that runs containers, with enough memory and disk.
#      Docker's free engine, Podman, Rancher Desktop, Colima or Docker Desktop will do, as
#      it finds them. What is missing it names, and installs or starts only after you say
#      yes: never Docker Desktop, whose licence larger companies pay for. Your system
#      asks for your password itself where that takes an administrator.
#   2. Ports: one that something here already uses is replaced by a free one.
#   3. The demo, in a container of its own, and its addresses.
#
# What it is allowed to do here: the demo runs a Docker of its own inside its container, so
# that container is started with --privileged, and the short one that starts it is given
# this machine's Docker socket. Both amount to root on the machine that Docker runs on: on
# Linux this one, on a Mac Docker's virtual machine, which can also reach the folders that
# it shares with the Mac (your home folder, as a rule). The demo uses none of them. If that
# is too much for this machine, use a virtual machine or a spare one.
# The image is named below by its SHA-256 digest, so what runs is the very image that
# passed the demo in CI, and a changed one is refused.
#
# With options:  curl -fsSL https://downloads.xogtatech.com/demo.sh | sh -s -- stop
#   stop      stops the demo; what it downloaded stays for the next time
#   remove    stops it and removes its data, its downloads and its image
#   all       every database this machine can run (hours, and about 45 GB)
#   --yes     yes to every question, for a machine with nobody at it
# Anything else goes to the demo as it is (--sources postgres,mysql ...).
set -u

REPO=ghcr.io/xogtatech/artio-demo
# The same digest is in demo.ps1; scripts/demo-pin.sh checks both, and sets a new one.
IMAGE=${ARTIO_DEMO_IMAGE:-$REPO@sha256:2c7206140b952c9f3b13c7de4b210d9e9865ed23435a74ed7ac4f5a724a9ab9b}
# Alpine 3, for one question on a Mac: how much disk Docker has free.
SMALL=alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
YES=${ARTIO_DEMO_YES:-0}
DOCKER=docker SOCK=/var/run/docker.sock PODMAN=0 SUDO="" OS="" WSL=0

say() { printf '%s\n' "$*"; }
ok() { printf '  ok       %s\n' "$*"; }
miss() { printf '  missing  %s\n' "$*"; }
stop() { printf '\n%s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# ask <question> <what it will run>: yes, or the end. The script itself comes on stdin
# from curl, so the answer is read from the terminal.
ask() {
  say ""; say "  $1"; say "  This runs:  $2"
  if [ "$YES" = 1 ]; then say "  yes (--yes)"; return 0; fi
  if ! (: < /dev/tty) 2>/dev/null; then
    stop "There is no terminal to ask at. Run that yourself, or give --yes, and then the same command again."
  fi
  printf '  Go ahead? [y/N] ' > /dev/tty
  read -r answer < /dev/tty || answer=n
  case $answer in y|Y|yes|Yes|YES) return 0 ;; esac
  stop "Nothing was changed. When it is there, run the same command again."
}

# run <command...>: shown before it runs, so nobody has to guess what is at work.
run() { say "  > $*"; "$@" || stop "That did not work: $*"; }

# quietly <command line>: its many lines are shown only when it fails.
quietly() {
  [ -z "$SUDO" ] || { sudo -v < /dev/tty; } 2>/dev/null || sudo -n true 2>/dev/null || stop "This needs an administrator's password. Nothing was changed."
  log=$(mktemp) || log=/dev/null
  printf '  at work ...'
  if sh -c "$1" > "$log" 2>&1 < /dev/null; then say " done"; rm -f "$log"; return 0; fi
  say " failed:"; tail -15 "$log" | sed 's/^/    /'; say "  (all of it: $log)"; return 1
}

docker_answers() { $DOCKER info >/dev/null 2>&1; }

wait_for_docker() { # <seconds>
  t=0; printf '  waiting for Docker'
  until docker_answers; do
    [ "$t" -lt "$1" ] || { say ""; return 1; }
    printf .; sleep 3; t=$((t + 3))
  done
  say " at work"
}

# ------------------------------------------------------------------- Linux --
linux_install() {
  # From the distribution's own packages, and from nowhere else: Docker's free
  # engine, or Podman where the distribution has that instead.
  what="Docker's free engine"
  if have apt-get; then cmd="$SUDO apt-get update && $SUDO apt-get install -y docker.io"
  elif have dnf; then what=Podman; cmd="$SUDO dnf install -y podman"
  elif have yum; then what=Podman; cmd="$SUDO yum install -y podman"
  elif have zypper; then what=Podman; cmd="$SUDO zypper --non-interactive install podman"
  elif have pacman; then cmd="$SUDO pacman -Sy --noconfirm docker"
  else stop "This script does not know how to install Docker or Podman here. When one of them is there, run the same command again."
  fi
  ask "Install $what? It takes an administrator; you may be asked for your password." "$cmd"
  quietly "$cmd" || stop "It could not be installed. What the package manager says is above."
}

linux_podman() { # Podman answers as Docker does, at a socket of the system's
  PODMAN=1 SOCK=/run/podman/podman.sock DOCKER="${SUDO:+sudo }podman"
  [ -z "$SUDO" ] || { sudo -v < /dev/tty; } 2>/dev/null || sudo -n true 2>/dev/null || stop "The demo needs Podman as an administrator has it, and so that password."
  if ! $SUDO test -S $SOCK; then
    [ -d /run/systemd/system ] || stop "Podman is here, but no systemd to open its socket with. Run this in another window, and then the same command again: ${SUDO:+sudo }podman system service --time=0 unix://$SOCK"
    ask "Podman is here. Open its socket, through which the demo is started?" "$SUDO systemctl start podman.socket"
    quietly "$SUDO systemctl start podman.socket" || stop "That did not work. What systemd says is above."
  fi
}

linux_start() {
  if [ -d /run/systemd/system ]; then cmd="$SUDO systemctl enable --now docker"
  else cmd="$SUDO service docker start"; fi
  ask "Docker is installed and not running. Start it?" "$cmd"
  quietly "$cmd" || stop "Docker did not start. What it says is above."
}

linux_docker() {
  have docker || have podman || { miss "Docker or Podman"; linux_install; }
  # "docker" can be Podman under that name.
  if ! have docker || docker --version 2>/dev/null </dev/null | grep -qi podman; then linux_podman; return; fi
  docker_answers && return
  # Installed, but is it at work, and may this account use it?
  if [ -z "$SUDO" ]; then
    linux_start; wait_for_docker 60 || stop "Docker was started and does not answer. $DOCKER info says why."
    return
  fi
  if [ ! -S /var/run/docker.sock ] || { [ -d /run/systemd/system ] && ! systemctl is-active -q docker; }; then
    miss "Docker at work"; linux_start
  fi
  docker_answers && return
  say "  Docker is there for administrators only, so this uses \"sudo docker\"; you may be asked for your password."
  { sudo -v < /dev/tty; } 2>/dev/null || sudo -n true 2>/dev/null || stop "It needs that password."
  DOCKER="sudo docker"
  wait_for_docker 60 || stop "Docker does not answer. \"sudo docker info\" says why."
}

# --------------------------------------------------------------------- Mac --
# A Mac runs containers in a small Linux machine. Docker Desktop is used when it is
# here, or whatever else answers as Docker. Otherwise the demo gets a machine of its own:
# Colima, Lima and Docker's command, as their makers publish them, in one folder
# of yours. No administrator, no Homebrew, and nothing outside that folder.
OWN=$HOME/.artio-demo
MACHINE=artio-demo # never "default": that is the one a person has made
own_env() { # this script's own Docker, and nobody else's settings
  PATH="$OWN/bin:$OWN/lima/bin:$PATH"
  COLIMA_HOME=$OWN/colima DOCKER_CONFIG=$OWN/docker DOCKER_HOST=unix://$OWN/colima/$MACHINE/docker.sock
  export PATH COLIMA_HOME DOCKER_CONFIG DOCKER_HOST
  unset LIMA_HOME DOCKER_CONTEXT COLIMA_PROFILE
  # Colima takes COLIMA_HOME only when it is there, and a person's own ~/.colima otherwise.
  mkdir -p "$OWN/colima" "$OWN/docker" || stop "$OWN cannot be made."
}

# fetch <url> <sha256> <file>: only what is the very file that was tested gets there.
fetch() {
  curl -fL --retry 3 --progress-bar -o "$3.part" "$1" < /dev/null || { rm -f "$3.part"; stop "This could not be downloaded: $1
Is there a proxy or a firewall in between? curl uses HTTPS_PROXY when it is set."; }
  [ "$(shasum -a 256 "$3.part" | cut -d' ' -f1)" = "$2" ] || { rm -f "$3.part"; stop "What came from $1 is not the file it should be. Something in between changed it, or it is damaged."; }
  mv "$3.part" "$3"
}

mac_own() { # the demo's own machine, made or started
  case $(sw_vers -productVersion) in 1[0-2].*) stop "That takes macOS 13 or later; this is $(sw_vers -productVersion). Install Docker Desktop, and run the same command again." ;; esac
  gb=8; [ "$HOST_MB" -lt 31000 ] || gb=12
  free=$(df -Pk "$HOME" | awk 'NR == 2 {print int($4 / 1048576)}')
  if [ ! -d "$OWN/colima/$MACHINE" ]; then
    [ "$free" -ge 25 ] || stop "The demo needs 25 GB of free disk, and this Mac has $free."
    ask "Give the demo a small Linux machine of its own, with Docker in it? No administrator is needed. All of it goes into one folder, and goes again with the word remove." \
      "download Colima 0.10.3, Lima 2.3.2 and Docker 29.10.2 (about 90 MB) into $OWN, and: colima start --profile $MACHINE --cpu 4 --memory $gb --disk 60"
    mkdir -p "$OWN/bin" "$OWN/lima" "$OWN/docker" || stop "$OWN cannot be made."
    if [ "$(uname -m)" = arm64 ]; then
      c=colima-Darwin-arm64 cs=980ad8bf61a4ca370243f4cb41401a61276dcd2c2502bee7b9b86f9250169f34
      l=lima-2.3.2-Darwin-arm64.tar.gz ls=40fcf4757d218735382c25ac69b82eb6cff87e85f55eb476352372080d92cf51
      d=aarch64 ds=d014808f55a299eb8f61c8c13c47fc673bf8092a92ff87c48b33dc975fe895f6
    else
      c=colima-Darwin-x86_64 cs=3082737fe8a98afda11cba7d9a20b6e56fe80c6153464beda04bec630758770b
      l=lima-2.3.2-Darwin-x86_64.tar.gz ls=ee8fdd7001c04ae27056b212cef451a5453fa9533858a2d74773dc8a179f9f6f
      d=x86_64 ds=9c6e016313cca6e838e902a8506e3da2aed0ebcbe0f1d40ca483e65e5523a14d
    fi
    fetch "https://github.com/abiosoft/colima/releases/download/v0.10.3/$c" "$cs" "$OWN/bin/colima"
    fetch "https://github.com/lima-vm/lima/releases/download/v2.3.2/$l" "$ls" "$OWN/lima.tgz"
    fetch "https://download.docker.com/mac/static/stable/$d/docker-29.10.2.tgz" "$ds" "$OWN/docker.tgz"
    chmod +x "$OWN/bin/colima" && tar -C "$OWN/lima" -xzf "$OWN/lima.tgz" && tar -C "$OWN/bin" --strip-components=1 -xzf "$OWN/docker.tgz" docker/docker ||
      stop "What was downloaded could not be unpacked in $OWN."
    rm -f "$OWN/lima.tgz" "$OWN/docker.tgz"
  fi
  own_env
  docker_answers && return
  if colima list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -qvx "$MACHINE"; then
    stop "Colima does not keep to $OWN and sees other machines of yours. This goes no further, so that none of them is changed."
  fi
  say "  starting the demo's own machine; the first time that takes some minutes"
  colima start --profile "$MACHINE" --activate=false --ssh-config=false --cpu 4 --memory "$gb" --disk 60 --vm-type vz > "$OWN/start.log" 2>&1 < /dev/null ||
    { tail -8 "$OWN/start.log" | sed 's/^/    /'; stop "The machine did not start. All it said is in $OWN/start.log. Where a company's rules keep such programs from running, Docker Desktop, set up by its administrators, is the way."; }
  [ -d "$OWN/colima/$MACHINE" ] || stop "Colima did not make the machine in $OWN, so this goes no further."
  wait_for_docker 120 || stop "The machine is there, and Docker in it does not answer. See $OWN/start.log."
}

mac_docker() {
  [ ! -d "$OWN/colima/$MACHINE" ] || { mac_own; return; } # from an earlier time
  if docker_answers; then
    # A demo that is there already goes on where it is.
    [ -z "$($DOCKER ps -q --filter name='^/?artio-demo$')" ] || return 0
    if [ "$(docker_gb)" -lt 7 ]; then miss "memory: Docker here has $(docker_gb) GB, and the demo needs 8. It is left as it is."
    elif ! roomy; then miss "disk: Docker here has $free_gb GB free, and the demo needs $need_gb. It is left as it is."
    else return 0; fi
    mac_own; return
  fi
  if [ -d /Applications/Docker.app ] && [ -z "${ARTIO_DEMO_NO_DESKTOP:-}" ]; then
    miss "Docker at work"
    ask "Start Docker Desktop?" "open -a Docker"
    open -a Docker || stop "Docker Desktop did not start."
    say "  The first time it asks for your agreement, and for a password, in its own window."
    have docker || PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"
    wait_for_docker 300 || stop "Docker does not answer yet. When it is at work, run the same command again."
    [ "$(docker_gb)" -ge 7 ] || stop "Docker Desktop has $(docker_gb) GB of memory, and the demo needs 8; 12 are better: Settings > Resources > Memory. Then run the same command again."
    return
  fi
  miss "Docker at work"
  mac_own
}

# --------------------------------------------------------------------------
docker_gb() {
  if [ $PODMAN = 1 ]; then echo $(((HOST_MB + 512) / 1024)); return; fi
  echo $((($($DOCKER info --format '{{.MemTotal}}' 2>/dev/null || echo 0) + 536870912) / 1073741824))
}

docker_free() { # GB free where the containers' files go; nothing when that cannot be told
  if [ "$OS" = Darwin ]; then $DOCKER run --rm "$SMALL" df -Pk / 2>/dev/null < /dev/null
  elif [ $PODMAN = 1 ]; then df -Pk /var/lib
  else
    root=$($DOCKER info --format '{{.DockerRootDir}}' 2>/dev/null)
    [ -e "$root" ] || root=$(dirname "$root")
    df -Pk "$root" 2>/dev/null
  fi | { read -r _; read -r _ _ _ kb _ && echo $((kb / 1048576)); }
}

# GB this run needs: the demo's programs (6), what it downloads for itself (9), and its data.
docker_need() {
  need=20
  ! $DOCKER image inspect "$IMAGE" >/dev/null 2>&1 || need=$((need - 6))
  ! $DOCKER volume inspect artio-demo-docker >/dev/null 2>&1 || need=$((need - 9))
  echo $need
}

roomy() { # whether Docker here has the disk for it
  free_gb=$(docker_free); need_gb=$(docker_need)
  [ -z "$free_gb" ] || [ "$free_gb" -ge "$need_gb" ]
}

# What is free at this moment, on Linux: a warning only, as what other programs hold can be
# given back, and an older kernel does not say it.
memory_now() {
  [ "$OS" = Linux ] || return 0
  [ -z "$($DOCKER ps -q --filter name='^/?artio-demo$' 2>/dev/null)" ] || return 0
  free_mb=$(while read -r what kb _; do [ "$what" != MemAvailable: ] || echo $((kb / 1024)); done < /proc/meminfo)
  [ -z "$free_mb" ] || [ "$free_mb" -ge 7000 ] ||
    say "  note     $((free_mb / 1024)) GB of that is free at the moment, and the demo uses up to 8. If it is slow or a step fails, close other programs and run it again."
}

# The demo's images that are here: this script's, and those that an earlier one of it brought.
images_here() {
  if [ -n "${ARTIO_DEMO_IMAGE:-}" ]; then $DOCKER image inspect --format '{{.Id}}' "$IMAGE" 2>/dev/null
  else $DOCKER images --no-trunc --format '{{.ID}}' "$REPO" 2>/dev/null | sort -u; fi
}

needs() {
  case $(uname -m) in x86_64|amd64|arm64|aarch64) ;; *) stop "The demo runs on x86-64 and on 64-bit Arm; this is $(uname -m)." ;; esac
  case $OS in
    Darwin) HOST_MB=$(($(sysctl -n hw.memsize) / 1048576)) ;;
    *) HOST_MB=$(while read -r what kb _; do [ "$what" != MemTotal: ] || echo $((kb / 1024)); done < /proc/meminfo) ;;
  esac
  floor=7400; [ "$OS" != Darwin ] || floor=12000 # a Mac keeps some for itself
  if [ "$HOST_MB" -lt $floor ]; then
    [ $WSL = 0 ] || stop "WSL has $((HOST_MB / 1024)) GB of memory, and the demo needs 8; 12 are better. Put this into %UserProfile%\\.wslconfig, run wsl --shutdown, and then the same command again:
  [wsl2]
  memory=12GB"
    stop "This machine has $((HOST_MB / 1024)) GB of memory. The demo's Docker needs 8 of its own."
  fi
  if [ "$OS" = Darwin ]; then mac_docker; else linux_docker; fi
  case $($DOCKER info --format '{{.OperatingSystem}} {{.SecurityOptions}}' 2>/dev/null) in
    *rootless*) stop "This Docker runs without root, and the demo runs a Docker of its own inside it, which needs one with root." ;;
  esac
  gb=$(docker_gb)
  if [ "$gb" -lt 7 ]; then
    stop "Docker has $gb GB of memory, and the demo needs 8."
  fi
  [ -n "$($DOCKER ps -q --filter name='^/?artio-demo$' 2>/dev/null)" ] || roomy ||
    stop "There are $free_gb GB of disk free for containers here, and the demo needs $need_gb. Free some, and run the same command again."
  if [ $PODMAN = 1 ]; then ok "Podman $($DOCKER version --format '{{.Client.Version}}'), with $gb GB of memory"
  else ok "Docker $($DOCKER version --format '{{.Server.Version}}'), with $gb GB of memory"; fi
  memory_now
}

# No awk outside the Mac's part: a small Linux can be without it (Fedora's in WSL is).
listening() { # the ports that something on this machine listens on
  if [ "$OS" = Darwin ]; then lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {n = split($9, a, ":"); print a[n]}'
  elif have ss; then ss -ltnH | while read -r _ _ _ at _; do echo "${at##*:}"; done
  else cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | while read -r _ at _ is _; do [ "$is" != 0A ] || echo $((0x${at##*:})); done
  fi
  # Windows' own programs, seen from WSL: the browser would reach them, and not the demo.
  [ $WSL = 0 ] || [ ! -x /mnt/c/Windows/System32/netstat.exe ] || /mnt/c/Windows/System32/netstat.exe -ano -p TCP 2>/dev/null </dev/null |
    tr -d '\r' | while read -r _ at _ is _; do [ "$is" != LISTENING ] || echo "${at##*:}"; done
}

download() { # the demo's image; the dots say that it is still at it
  printf '  downloading'
  while :; do sleep 5; printf .; done & dots=$!
  $DOCKER pull -q "$IMAGE" >/dev/null; got=$?
  kill $dots; wait $dots 2>/dev/null
  if [ $got = 0 ]; then say " done"; else say ""; fi
  return $got
}

# The first run downloads the databases and the rest from Docker Hub, from inside a container.
# A firewall in between is found here, and not some minutes later in a log.
reaches() {
  $DOCKER volume inspect artio-demo-docker >/dev/null 2>&1 && return
  why=$($DOCKER run --rm --entrypoint curl "$IMAGE" -sS -o /dev/null -m 20 https://registry-1.docker.io/v2/ 2>&1 < /dev/null) ||
    stop "This machine reaches the internet and a container on it does not reach Docker Hub: $(printf '%s' "$why" | tail -1)
The demo downloads its databases from there. A company's firewall or proxy can be in between, or the rules of a second Docker or Podman on this machine: with both here, use the one that was here first."
}

main() {
  if [ "${1:-}" = --yes ]; then YES=1; shift; fi
  case ${1:-} in -h|--help) say "See the beginning of https://downloads.xogtatech.com/demo.sh"; exit 0 ;; esac
  OS=$(uname -s)
  case $OS in Darwin|Linux) ;; *) stop "This is for a Mac, for Linux and for WSL 2. On Windows, in PowerShell: irm https://downloads.xogtatech.com/demo.ps1 | iex" ;; esac
  ! grep -qi microsoft /proc/version 2>/dev/null || WSL=1
  if [ "$(id -u)" != 0 ]; then
    if have sudo; then SUDO=sudo; elif [ "$OS" = Linux ] && ! docker_answers; then stop "This needs an administrator, and there is no sudo here. Run it as root."; fi
  fi
  case ${1:-} in
    stop|remove)
      if [ -d "$OWN/colima/$MACHINE" ]; then
        # The demo's own machine, by its name. Colima is asked to stop it and never to delete:
        # what goes is this one folder, in which all of it lies.
        own_env
        colima stop --profile "$MACHINE" >/dev/null 2>&1 < /dev/null
        if [ "$1" = stop ]; then say "The demo and its machine are stopped. The same command without \"stop\" starts them again."
        else rm -rf "$HOME/.artio-demo"; say "The demo, its machine and $OWN are removed."; fi
        exit 0
      fi
      if ! have docker && have podman; then DOCKER="${SUDO:+sudo }podman" SOCK=/run/podman/podman.sock
        $SUDO test -S $SOCK || $SUDO systemctl start podman.socket || stop "Podman does not answer, so the demo is not running."
      else
        have docker || stop "Neither Docker nor Podman is here, so there is no demo to $1."
        docker_answers || { [ -z "$SUDO" ] || DOCKER="sudo docker"; docker_answers; } || stop "Docker does not answer, so the demo is not running."
      fi
      here=$(images_here); [ -n "$here" ] || { say "The demo is not here."; exit 0; }
      $DOCKER run --rm --privileged -v "$SOCK:/var/run/docker.sock" "$(printf '%s\n' "$here" | head -1)" "$1" || exit 1
      [ "$1" != remove ] || { for i in $here; do $DOCKER rmi "$i" >/dev/null 2>&1; done; say "Its image is removed as well. What runs containers here stays."; }
      exit 0 ;;
  esac
  [ -n "${ARTIO_DEMO_FROM_WINDOWS:-}" ] || { say "Artio's demo: a bank's data, protected before it reaches the lake."; say ""; say "1. What the demo needs"; }
  needs
  say ""; say "2. Ports, and 3. the demo. Its programs are downloaded first, about 1.6 GB."
  say "  Its container runs with --privileged and is started through Docker's socket: root, where Docker runs."
  taken=$(listening | sort -un | tr '\n' ' ')
  download || $DOCKER image inspect "$IMAGE" >/dev/null 2>&1 || stop "The demo could not be downloaded from ghcr.io. Is there a proxy or a firewall in between?"
  reaches
  $DOCKER run --rm --privileged -v "$SOCK:/var/run/docker.sock" -e ARTIO_TAKEN="$taken" "$IMAGE" "$@" < /dev/null
}

# All of it is read before any of it runs: a download that breaks off does nothing.
main "$@"
