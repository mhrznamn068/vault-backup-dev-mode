# Vault Backup & Restore

A simple solution for backing up and restoring HashiCorp Vault secrets using the Vault HTTP API. Designed for development environments where Raft/Consul storage snapshots are not available.

## Why This Tool?

**Standard Vault backup methods don't work in dev mode:**
- ❌ **Raft snapshots**: Not available in dev mode (uses in-memory storage)
- ❌ **Consul snapshots**: Not available in dev mode (uses file storage)
- ❌ **Storage backend snapshots**: Dev mode doesn't support production storage backends


## Quick Start

1. **Set environment variables:**
   ```bash
   export VAULT_ADDR="http://your-vault:8200"
   export VAULT_TOKEN="your-token"
   ```

2. **Run backup:**
   ```bash
   docker-compose up --build
   ```

3. **Restore:**
   ```bash
   ./restore.sh --dry-run  # Test first
   ./restore.sh            # Actual restore
   ```

## Usage

### Backup
```bash
./backup.sh
# Saves to: /backup/vault-secrets/
```

### Restore
```bash
./restore.sh --dry-run    # See what would be restored
./restore.sh              # Normal restore
./restore.sh --force      # Overwrite existing secrets
```

## Permissions Required

Your Vault token needs:
- `read` on `sys/mounts`
- `list` and `read` on KV mounts (backup)
- `create` and `update` on KV mounts (restore)

## File Structure

```
vault-backup/
├── backup.sh              # Backup script
├── restore.sh             # Restore script
├── Dockerfile             # Container definition
├── docker-compose.yml     # Docker Compose config
└── README.md              # This file
```

## Backup Structure

```
/backup/vault-secrets/
└── secret/
    └── foo/
        └── bar/
            └── baz.json
```

Each secret is saved as a JSON file with the complete Vault API response.

---

**Note**: This tool is designed for development environments. For production, use proper storage backend snapshots when available.
