# syntax=docker/dockerfile:1.7

# =========================================================================
# Stage 1 : builder
#   - installs the build dependencies required by the audio packages
#     (sounddevice/numpy rely on PortAudio/OpenBLAS)
#   - builds a self-contained virtualenv, copied as-is into the final image
# =========================================================================
FROM python:3.12-slim AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        portaudio19-dev \
        libasound2-dev \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:${PATH}"

# Pin the version via a build-arg if you need reproducibility, e.g.:
#   docker build --build-arg SENDSPIN_VERSION=1.2.3 .
ARG SENDSPIN_VERSION=""
RUN pip install --upgrade pip \
    && pip install "sendspin${SENDSPIN_VERSION:+==${SENDSPIN_VERSION}}"

# =========================================================================
# Stage 2 : runtime image
#   - minimal image, no compiler
#   - only the shared libraries required at runtime
# =========================================================================
FROM python:3.12-slim AS runtime

LABEL org.opencontainers.image.title="sendspin-client" \
      org.opencontainers.image.description="Sendspin daemon - synchronized multi-room audio player" \
      org.opencontainers.image.source="https://github.com/Sendspin/sendspin-cli" \
      org.opencontainers.image.licenses="Apache-2.0"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:${PATH}" \
    XDG_CONFIG_HOME=/config \
    XDG_RUNTIME_DIR=/tmp/runtime \
    SENDSPIN_LOG_LEVEL=INFO

# libportaudio2/libasound2 : access to audio devices (ALSA/PortAudio)
# libpulse0              : hardware volume control (SENDSPIN_HARDWARE_VOLUME)
# libasound2-plugins     : ALSA→PulseAudio adapter (libasound_module_pulse.so)
#                          required so that sounddevice/PortAudio, built
#                          without a native Pulse backend, can route via PULSE_SERVER
# libopenblas0           : numpy runtime dependency
# tini                   : proper init system (PID 1, zombie reaping, signals)
RUN apt-get update && apt-get install -y --no-install-recommends \
        libportaudio2 \
        libasound2 \
        libasound2-plugins \
        libpulse0 \
        libopenblas0 \
        tini \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/venv /opt/venv

# Dedicated non-root user, member of the "audio" group to access /dev/snd
RUN groupadd --system sendspin \
    && useradd --system --gid sendspin --groups audio \
        --home-dir /config --shell /usr/sbin/nologin sendspin \
    && mkdir -p /config /tmp/runtime \
    && chown -R sendspin:sendspin /config /tmp/runtime

# --- entrypoint: translates SENDSPIN_* variables into CLI options, --------
# --- then execs sendspin. Written directly here via a COPY heredoc. -------
COPY --chown=sendspin:sendspin <<'EOF' /usr/local/bin/entrypoint.sh
#!/usr/bin/env bash
set -euo pipefail

# If the first argument does not start with "-", it is treated as an
# explicit subcommand (e.g. `audio-devices list`, `servers list`) and
# sendspin is run as-is, without injecting "daemon" or the options
# derived from environment variables.
if [[ $# -gt 0 && "${1:0:1}" != "-" ]]; then
    echo "[entrypoint] Starting: sendspin $*"
    exec sendspin "$@"
fi

args=(daemon)

add_opt() {
    # add_opt VAR_NAME "--flag"
    local var_name="$1"
    local flag="$2"
    local value="${!var_name:-}"
    if [[ -n "$value" ]]; then
        args+=("$flag" "$value")
    fi
}

add_opt SENDSPIN_URL              "--url"
add_opt SENDSPIN_NAME             "--name"
add_opt SENDSPIN_ID               "--id"
add_opt SENDSPIN_AUDIO_DEVICE     "--audio-device"
add_opt SENDSPIN_AUDIO_FORMAT     "--audio-format"
add_opt SENDSPIN_LOG_LEVEL        "--log-level"
add_opt SENDSPIN_LISTEN_PORT      "--port"
add_opt SENDSPIN_HARDWARE_VOLUME  "--hardware-volume"
add_opt SENDSPIN_STATIC_DELAY_MS  "--static-delay-ms"
add_opt SENDSPIN_MANUFACTURER     "--manufacturer"
add_opt SENDSPIN_PRODUCT_NAME     "--product-name"
add_opt SENDSPIN_INTERFACE        "--interface"
add_opt SENDSPIN_HOOK_START       "--hook-start"
add_opt SENDSPIN_HOOK_STOP        "--hook-stop"
add_opt SENDSPIN_HOOK_SET_VOLUME  "--hook-set-volume"

# Allows passing additional/raw CLI arguments via `docker run ... <args>`
# or via `command:` in docker-compose; they are appended as-is.
if [[ $# -gt 0 ]]; then
    args+=("$@")
fi

echo "[entrypoint] Starting: sendspin ${args[*]}"
exec sendspin "${args[@]}"
EOF

RUN chmod +x /usr/local/bin/entrypoint.sh

USER sendspin
WORKDIR /config

# Default daemon listening port (TCP for connections, UDP for mDNS)
EXPOSE 8927/tcp 5353/udp

VOLUME ["/config"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD pgrep -f "sendspin( |$)" > /dev/null || exit 1

ENTRYPOINT ["tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD []
