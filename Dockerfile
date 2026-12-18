##
## Build Stage
##
FROM debian:trixie-slim AS build
WORKDIR /usr/src

# Install build dependencies and sendspin
RUN apt-get update && apt-get upgrade -y && \
  apt-get install -y \
  libportaudio2 \
  python3-pip \
  python3-dev \
  gcc && \
  rm -rf /var/lib/apt/lists/* && \
  rm -rf /usr/lib/python3.13/EXTERNALLY-MANAGED && \
  pip install --prefix=/install sendspin

##
## Runtime Stage
##
FROM debian:trixie-slim
WORKDIR /usr/src

# Install only runtime dependencies
RUN apt-get update && \
  apt-get install -y \
  libportaudio2 \
  pipewire-alsa \
  python3 && \
  apt-get clean && \
  rm -rf /var/lib/apt/lists/*

# Copy installed Python packages from build stage
COPY --from=build /install/local /usr/local

# Create audio group with host's GID (usually 29) and sendspin user
RUN groupadd -g 1001 sendspin && \
  useradd -u 1001 -g 1001 -G audio -r -s /bin/false sendspin

# Create entrypoint script that accepts additional arguments
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# Set default environment variables
ENV SENDSPIN_SERVER=localhost
ENV SENDSPIN_PORT=8927
ENV SENDSPIN_CLIENT_NAME=sendspin-pioneer
ENV SENDSPIN_DEVICE=0

USER sendspin

ENTRYPOINT ["/entrypoint.sh"]
CMD []
