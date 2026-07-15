# Lalapinta LiveKit Infrastructure

This folder contains the setup artifacts for the two new dedicated LiveKit VMs:

| Node | DNS | TURN DNS | Recommended machine |
|---|---|---|---|
| Live streams | `livekit.lalapinta.com` | `livekit-turn.lalapinta.com` | `c2-standard-16`, fallback `n2-highcpu-16` |
| Calls/group calls | `livekit-calls.lalapinta.com` | `livekit-calls-turn.lalapinta.com` | `n2-highcpu-16` |

Both nodes must use the same `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` already used by the Supabase `livekit-token` function. Do not generate different keys per VM, or existing token signing will only work on one server.

## Firewall

Open these inbound ports on both VMs:

```text
80/tcp
443/tcp
7881/tcp
3478/udp
5349/tcp
50000-60000/udp
```

## Direct setup

On the live VM:

```sh
sudo env \
  LIVEKIT_API_KEY='your-existing-key' \
  LIVEKIT_API_SECRET='your-existing-secret' \
  ./setup-livekit-live.sh
```

On the calls VM:

```sh
sudo env \
  LIVEKIT_API_KEY='your-existing-key' \
  LIVEKIT_API_SECRET='your-existing-secret' \
  ./setup-livekit-calls.sh
```

The scripts support Ubuntu and Debian. They install Docker, Caddy, Certbot, create `/opt/lalapinta/livekit`, configure LiveKit, obtain the TURN TLS certificate, and start the container.

## Screenplay

Two remote Screenplay files are included:

```text
Screenplay.live.yaml
Screenplay.calls.yaml
```

Before running them, store the shared LiveKit key and secret in crowstore and replace the `CROWSTORE_TOKEN_*` placeholders in both files.

## Cutover

Configure and verify the new calls node first because it does not disturb current live users. Do not point `livekit.lalapinta.com` to the new live VM until the live node has passed HTTPS, container, and a real room join test.
