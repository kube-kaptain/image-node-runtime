#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# test-docker-image.bash - postDockerTests hook: check each built image holds
# the Node the Dockerfile pins, for its own architecture, and nothing to
# install packages with.
#
# Both images are checked without running them. The user they are set to run
# as is read from their settings. Their files are listed from a container
# that is made and never started, and the list must hold no package manager
# and no headers. Node is copied out, its header is read to see which machine
# it is for, and the version it carries is looked for in it.
#
# The image of the platform this machine runs natively is then run. Node says
# its version and who it is running as, and fails to write to /app. It makes
# an HTTPS request and formats a date in another time zone, with the system's
# CA certificates and time zones hidden from it. Last, a server is started
# from a script the way a server built on this image starts, with the root
# filesystem read-only, and is asked for an answer.
#
# The other platform's image is not started: it would run under emulation.
#
# Inputs (environment variables):
#   DOCKER_IMAGE_FULL_URI - The image built, without its platform suffix
#   DOCKER_PLATFORM       - The platforms built, comma separated
#   IMAGE_BUILD_COMMAND   - podman or docker (default: docker)
#   OUTPUT_SUB_PATH       - Build output directory (default: kaptain-out)
#
set -euo pipefail

DOCKER_IMAGE_FULL_URI="${DOCKER_IMAGE_FULL_URI:?DOCKER_IMAGE_FULL_URI is required}"
DOCKER_PLATFORM="${DOCKER_PLATFORM:?DOCKER_PLATFORM is required}"
IMAGE_BUILD_COMMAND="${IMAGE_BUILD_COMMAND:-docker}"
OUTPUT_SUB_PATH="${OUTPUT_SUB_PATH:-kaptain-out}"

DOCKERFILE="src/docker/Dockerfile"
TEST_DIR="${OUTPUT_SUB_PATH}/docker-test"

# The user the Dockerfile sets, and a port anyone may listen on
WANTED_USER="4242:4242"
SERVER_PORT="8080"

case "$(uname -m)" in
  x86_64|amd64) native_platform="linux/amd64" ;;
  aarch64|arm64) native_platform="linux/arm64" ;;
  *) native_platform="" ;;
esac

# The server started by the last test, for as long as it is running
server_container=""

stop_server() {
  if [[ -n "${server_container}" ]]; then
    "${IMAGE_BUILD_COMMAND}" rm -f "${server_container}" > /dev/null 2>&1 || true
    server_container=""
  fi
}
trap stop_server EXIT

fail() {
  echo "FAILED: $1" >&2
  exit 1
}

# What the Dockerfile pins, so the test cannot fall out of step with it
wanted_node=$(sed -n 's/^FROM docker\.io\/library\/node:\([0-9.]*\)-.*/\1/p' "${DOCKERFILE}")
[[ -n "${wanted_node}" ]] || fail "no Node version was found in ${DOCKERFILE}"

# The machine an ELF file is built for, as the two bytes at offset 18 of its
# header: 3e00 is x86-64 and b700 is AArch64
elf_machine() {
  od -An -tx1 -j18 -N2 "$1" | tr -d ' \n'
}

test_without_running() {
  local image="$1"
  local platform="$2"
  local inspect_dir="${TEST_DIR}/${platform//\//-}-inspect"
  local wanted_machine
  local container
  local found

  case "${platform}" in
    linux/amd64) wanted_machine="3e00" ;;
    linux/arm64) wanted_machine="b700" ;;
    *) fail "no check is written for platform ${platform}" ;;
  esac

  found=$("${IMAGE_BUILD_COMMAND}" image inspect --format '{{.Config.User}}' "${image}")
  [[ "${found}" == "${WANTED_USER}" ]] || fail "${image} is set to run as '${found}', and should be ${WANTED_USER}"

  mkdir -p "${inspect_dir}"
  container=$("${IMAGE_BUILD_COMMAND}" create "${image}")
  "${IMAGE_BUILD_COMMAND}" export "${container}" | tar -tf - > "${inspect_dir}/files.txt"
  "${IMAGE_BUILD_COMMAND}" cp "${container}:/usr/local/bin/node" "${inspect_dir}/node"
  "${IMAGE_BUILD_COMMAND}" rm "${container}" > /dev/null

  # Any of these, as a file or a folder, anywhere in the image. The first
  # twenty found are enough to say what went wrong.
  found=$(grep -m 20 -E '(^|/)(npm|npx|corepack|yarn|yarnpkg|pnpm|pnpx|node_modules|include/node)(/|$)' "${inspect_dir}/files.txt" || true)
  [[ -z "${found}" ]] || fail "${image} holds what should have been left behind, starting with:
${found}"

  found=$(elf_machine "${inspect_dir}/node")
  [[ "${found}" == "${wanted_machine}" ]] || fail "node in ${image} is for machine ${found}, and should be for ${wanted_machine}"

  LC_ALL=C grep -aqF "v${wanted_node}" "${inspect_dir}/node" \
    || fail "node in ${image} does not carry the version ${wanted_node} that the Dockerfile pins"

  echo "  node ${wanted_node} is there and is for ${platform}, set to run as ${WANTED_USER}, with no package manager"
}

test_by_running() {
  local image="$1"
  local found

  found=$("${IMAGE_BUILD_COMMAND}" run --rm --network none "${image}" --version)
  [[ "${found}" == "v${wanted_node}" ]] || fail "node says ${found}, and the Dockerfile pins ${wanted_node}"

  found=$("${IMAGE_BUILD_COMMAND}" run --rm --network none "${image}" -p 'process.getuid() + ":" + process.getgid()')
  [[ "${found}" == "${WANTED_USER}" ]] || fail "node runs as ${found}, and should run as ${WANTED_USER}"

  # The server must not be able to rewrite its own code, and it must be the
  # folder's owner that stops it: nothing here makes the filesystem read-only
  if "${IMAGE_BUILD_COMMAND}" run --rm --network none "${image}" -e 'require("fs").writeFileSync("/app/written", "")' > "${TEST_DIR}/write.log" 2>&1; then
    fail "node could write to /app"
  fi
  grep -q 'EACCES' "${TEST_DIR}/write.log" \
    || { cat "${TEST_DIR}/write.log" >&2; fail "node failed to write to /app, and not for want of permission"; }

  echo "  node ${wanted_node} runs as ${WANTED_USER} and cannot write to /app"
}

# Node holds its own CA certificates and its own time zones, and the image
# relies on that. The base image has both as well, so an empty folder is
# mounted over each to show Node is not using them.
#
# Any answer to the request, even a refusal, means the certificate was
# accepted. The date is midsummer in Auckland, thirteen hours ahead of UTC,
# which takes knowing its daylight saving as well as its zone.
test_certificates_and_time_zones() {
  local image="$1"
  local empty="${TEST_DIR}/empty"
  local found

  mkdir -p "${empty}"
  found=$("${IMAGE_BUILD_COMMAND}" run --rm \
    -v "$(pwd)/${empty}:/etc/ssl/certs:ro" \
    -v "$(pwd)/${empty}:/usr/share/zoneinfo:ro" \
    "${image}" -e 'fetch("https://ghcr.io/v2/").then(() => console.log(new Date("2026-01-01T00:00:00Z").toLocaleString("sv-SE", { timeZone: "Pacific/Auckland" })))' 2> "${TEST_DIR}/fetch.log") \
    || { cat "${TEST_DIR}/fetch.log" >&2; fail "node could not make an HTTPS request with its own CA certificates"; }
  [[ "${found}" == "2026-01-01 13:00:00" ]] || fail "node gives '${found}' for midnight UTC on 2026-01-01 in Auckland, and should give 2026-01-01 13:00:00"

  echo "  node makes an HTTPS request and knows Auckland's time, with only what it holds itself"
}

# Started the way a server built on this image starts: its files in /app, and
# the script to run given as the command. It is asked from inside its own
# container, so no port has to be opened on this machine.
test_serving() {
  local image="$1"
  local app="${TEST_DIR}/app"
  local found

  mkdir -p "${app}"
  cat > "${app}/server.mjs" <<EOF
import { createServer } from 'node:http';

createServer((request, response) => {
  response.end('served by ' + process.getuid() + ' from ' + process.cwd());
}).listen(${SERVER_PORT}, '0.0.0.0');
EOF
  cat > "${app}/ask.mjs" <<EOF
// The server may not be listening yet, so ask until it answers
for (let tries = 0; ; tries++) {
  try {
    const response = await fetch('http://127.0.0.1:${SERVER_PORT}/');
    console.log(await response.text());
    break;
  } catch (error) {
    if (tries === 50) {
      throw error;
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
}
EOF

  server_container=$("${IMAGE_BUILD_COMMAND}" run -d --read-only --network none -v "$(pwd)/${app}:/app:ro" "${image}" server.mjs)
  found=$("${IMAGE_BUILD_COMMAND}" exec "${server_container}" /usr/local/bin/node ask.mjs 2> "${TEST_DIR}/ask.log") \
    || { cat "${TEST_DIR}/ask.log" >&2; "${IMAGE_BUILD_COMMAND}" logs "${server_container}" >&2 || true; fail "the server did not answer on port ${SERVER_PORT}"; }
  stop_server
  [[ "${found}" == "served by ${WANTED_USER%%:*} from /app" ]] || fail "the server answered '${found}'"

  echo "  a server answers on port ${SERVER_PORT} with the root filesystem read-only"
}

mkdir -p "${TEST_DIR}"
IFS=',' read -r -a platforms <<< "${DOCKER_PLATFORM}"

for platform in "${platforms[@]}"; do
  image="${DOCKER_IMAGE_FULL_URI}-${platform//\//-}"
  echo "--- ${image}"
  test_without_running "${image}" "${platform}"
  if [[ "${platform}" == "${native_platform}" ]]; then
    test_by_running "${image}"
    test_certificates_and_time_zones "${image}"
    test_serving "${image}"
  else
    echo "  not started on this machine"
  fi
done

echo "Image tests passed"
