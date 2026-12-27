# Пакет Linux собирается в Debian 12: тогда он запускается на Debian 12, Ubuntu 24.04 и новее.
# Собранный на свежей системе требует её же glibc и на остальных не открывается.
FROM docker.io/library/debian:12
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils zip file binutils build-essential clang cmake ninja-build pkg-config libstdc++-12-dev \
    libgtk-3-dev libmpv-dev libpulse-dev libepoxy-dev
