# What the Linux archive is built in: ubuntu 22.04, whose glibc is 2.35, so that no image needs more than
# libcxx22's floor, 2.34; build/check-images-linux.sh enforces that. build/linux/base-image pins the base by
# digest, and build/build-linux-container.sh passes it. The packages are not pinned: they are what
# build/check-host.sh lists and shipyard's scripts run. gcc and g++ compile nothing: clang22 links with their
# crt files and libgcc.
ARG BASE_IMAGE
FROM ${BASE_IMAGE}
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates cmake curl g++ gcc git gzip libc6-dev ninja-build patch perl python3 python3-yaml tar xz-utils && \
    rm -rf /var/lib/apt/lists/*
