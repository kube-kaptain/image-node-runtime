# Image Node Runtime

Node.js and nothing else, for running JS back or front end server processes
built natively or in a different image such as `image-node-pnpm` or similar.


## Purpose

A server that is built before its image is made needs no package manager to
run, and no shell. Whatever else is in its image is only more to patch and
more for an intruder to use. This image holds:

- **Node.js**, the one program, from the official image, pinned by digest
- **Distroless cc for Debian 13** under it, pinned by digest: glibc,
  libstdc++ and libgcc, which are all Node asks of the system it runs on

There is no npm, npx, pnpm, corepack or yarn, no headers and no shell. Nothing
is installed from a package repository, and nothing is run to build it.

It is the other half of
[image-node-pnpm](https://github.com/kube-kaptain/image-node-pnpm), which
[layer-node-pnpm-build](https://github.com/kube-kaptain/layer-node-pnpm-build)
builds with. Both take Node from the same image at the same digest, so what
builds a server and what runs it are the same Node.


## Versioning

The version is Node's, from the Dockerfile's `FROM` line, plus a build
counter: `24.22.3` produces `24.22.3.1`, `24.22.3.2`, etc.

When raising Node or the base under it, pick an image at least two weeks old,
by the day it was built. Raise Node here and in image-node-pnpm together.


## Use

```dockerfile
FROM ghcr.io/kube-kaptain/image/image-node-runtime:24.22.3.1@sha256:...

COPY output/ /app/

ENV NITRO_HOST=0.0.0.0
ENV NITRO_PORT=8080
EXPOSE 8080
CMD ["server/index.mjs"]
```

The entrypoint is Node and the working folder is `/app`, so `CMD` is only the
script to run, with any arguments for it.

- **No shell.** `CMD` must be in its JSON form, as above, and a Dockerfile
  built on this image cannot use `RUN`.
- **Not root.** The server runs as `4242:4242`, which has no name and no home
  folder. Have it listen on a port above 1023: not every runtime will let it
  have a lower one.
- **Its code is not its own.** `/app` belongs to root, and so does what is
  copied into it, unless `COPY` is told otherwise. The server can read it and
  cannot change it. The image runs with a read-only root filesystem; mount a
  volume wherever the server has to write.
- **`NODE_ENV` is `production`.**
- **Node's own CA certificates and time zones** are what it uses. Nothing has
  to be added for HTTPS requests or for dates in other time zones.
