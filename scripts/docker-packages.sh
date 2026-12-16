#!/usr/bin/env bash
# Linux only. Install the real Docker client independently of distro engine packages.
# Keep unrelated desktop clients and the Podman runtime in the general inventory.
docker_managed_package() {
  local name=${1%%[:=]*}
  name=${name%.aarch64}
  case ${name%.x86_64} in
    docker|docker.io|docker.io-cli|docker-ce|docker-ce-cli|docker-ce-rootless-extras) return 0 ;;
    docker-engine|docker-desktop|docker-cli|docker-client|docker-buildx*|docker-compose*) return 0 ;;
    containerd.io|moby-engine|moby-cli|moby-buildx*|moby-compose*|podman-docker) return 0 ;;
    *) return 1 ;;
  esac
}
