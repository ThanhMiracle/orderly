#!/usr/bin/env bash
set -euo pipefail
dest=${1:?Pass an installation directory}
mkdir -p "$dest"
install_scanner() {
  local tool=$1 url=$2 hash=$3 archive="$dest/$1.tar.gz"
  curl -fsSL --retry 3 --retry-all-errors "$url" -o "$archive"
  echo "$hash  $archive" | sha256sum -c -
  tar -xzf "$archive" -C "$dest" "$tool"
  rm "$archive"
}
install_scanner gitleaks https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz 551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
install_scanner trivy https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6
