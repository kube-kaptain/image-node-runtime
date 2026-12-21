# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Kaptain contributors (Fred Cooke)
#
# Node.js and nothing else, for running a JavaScript server that was built
# somewhere else. No package manager, no shell, and not root.
#
# Both images below are pinned by digest, nothing is installed from a package
# repository, and nothing is run, so a rebuild gets the same things. When
# raising a version here, pick one at least two weeks old. For an image that
# means the day it was built, not the day its contents were released.

# --- Node ------------------------------------------------------------------------
#
# This FROM line is where the image's version comes from: the Node version in
# it, plus a build counter. It is the image image-node-pnpm builds with, at
# the same digest, so what builds a server and what runs it are the same Node.
# Raise the two together.
FROM docker.io/library/node:24.22.3-trixie-slim@sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4 AS node

# --- The runtime -----------------------------------------------------------------
#
# Distroless cc for Debian 13: glibc, libstdc++ and libgcc, which are all Node
# asks of the system it runs on. There is no shell in it and no package
# manager.
#
# It is published without versions, so the digest is all there is to pin.
# This one was published 2026-12-05.
FROM gcr.io/distroless/cc-debian13@sha256:2ff50a5ca32d33e00b1889977ea63e1baec14ae20cc6e0d4eb7559cf788934a0

# Node is one program. npm, npx, corepack, yarn and the headers stay behind.
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/LICENSE /usr/share/doc/node/LICENSE

ENV NODE_ENV=production

# The folder the server goes in, owned by root: the server can read its own
# code and cannot rewrite it. It is copied from an empty folder so that it is
# in the image. WORKDIR alone does not put it there with every builder, and
# one made when a container starts belongs to the user below.
COPY --from=node /srv /app
WORKDIR /app

# A number, not a name, so that runAsNonRoot can see it is not root.
USER 4242:4242

# A server built on this image gives only its script, as CMD.
ENTRYPOINT ["/usr/local/bin/node"]
