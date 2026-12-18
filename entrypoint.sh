#!/bin/sh
exec /usr/local/bin/sendspin --headless \
  --url="ws://${SENDSPIN_SERVER}:${SENDSPIN_PORT}/sendspin" \
  --name="${SENDSPIN_CLIENT_NAME}" \
  --audio-device="${SENDSPIN_DEVICE}" \
  --id="${SENDSPIN_CLIENT_ID}" \
  "$@"

