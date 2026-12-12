#!/bin/zsh
# Runs containerlab inside a container (documented approach for macOS + Docker Desktop).
# Usage: ./clab.sh deploy | destroy --cleanup | inspect | graph | graph --drawio
cd ${0:A:h}
NET=(--network host)
# The web graph must publish its port: Docker Desktop's host network is not reachable from macOS by default.
[[ $1 == graph && $* != *--drawio* && $* != *--mermaid* ]] && { NET=(-p 50080:50080); echo "Topology view: http://localhost:50080"; }
docker run --rm $([ -t 0 ] && echo -it) --privileged "${NET[@]}" --pid=host \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v /run/netns:/run/netns \
  -v "$PWD":"$PWD" -w "$PWD" \
  ghcr.io/srl-labs/clab:0.83.0 containerlab "$@" -t leaf-spine.clab.yml
