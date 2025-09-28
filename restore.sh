#!/bin/bash

set -e

# Configuration
VAULT_ADDR="${VAULT_ADDR:-http://localhost:8200}"
VAULT_TOKEN="${VAULT_TOKEN}"
BACKUP_DIR="/backup/vault-secrets"

# Parse command line arguments
DRY_RUN=false
FORCE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --force)
            FORCE=true
            shift
            ;;
        --help)
            echo "Usage: $0 [OPTIONS]"
            echo "Options:"
            echo "  --dry-run    Show what would be restored without actually restoring"
            echo "  --force      Overwrite existing secrets without prompting"
            echo "  --help       Show this help message"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Function to make API calls to Vault
vault_api_call() {
    local method="$1"
    local path="$2"
    local data="$3"
    
    local url="${VAULT_ADDR}/v1/${path}"
    
    if [[ -n "$data" ]]; then
        curl -s -X "$method" -H "X-Vault-Token: ${VAULT_TOKEN}" -H "Content-Type: application/json" -d "$data" "$url"
    else
        curl -s -X "$method" -H "X-Vault-Token: ${VAULT_TOKEN}" "$url"
    fi
}

# Function to restore a single secret
restore_secret() {
    local backup_file="$1"
    local mount_path="$2"
    local secret_path="$3"
    
    echo "  Restoring secret: $secret_path"
    
    # Read the backup file
    if [[ ! -f "$backup_file" ]]; then
        echo "    ✗ Backup file not found: $backup_file"
        return 1
    fi
    
    # Extract the secret data from the backup
    local secret_data
    secret_data=$(jq -r '.data.data' "$backup_file" 2>/dev/null)
    
    if [[ "$secret_data" == "null" ]] || [[ -z "$secret_data" ]]; then
        echo "    ✗ No secret data found in backup file"
        return 1
    fi
    
    # Check if secret already exists (unless force is enabled)
    if [[ "$FORCE" != true ]]; then
        local existing_response
        existing_response=$(vault_api_call "GET" "${mount_path}/data/${secret_path}")
        
        if [[ $? -eq 0 ]] && [[ "$existing_response" != *"errors"* ]]; then
            echo "    ⚠ Secret already exists. Use --force to overwrite."
            return 0
        fi
    fi
    
    # Prepare the data for KV v2 API
    local restore_data
    restore_data=$(echo "$secret_data" | jq '{data: .}')
    
    if [[ "$DRY_RUN" == true ]]; then
        echo "    [DRY RUN] Would restore to: ${mount_path}/data/${secret_path}"
        echo "    [DRY RUN] Data: $(echo "$restore_data" | jq -c .)"
        return 0
    fi
    
    # Restore the secret using KV v2 API
    local restore_response
    restore_response=$(vault_api_call "POST" "${mount_path}/data/${secret_path}" "$restore_data")
    
    if [[ $? -eq 0 ]] && [[ "$restore_response" != *"errors"* ]]; then
        echo "    ✓ Successfully restored to ${mount_path}/data/${secret_path}"
        return 0
    else
        echo "    ✗ Failed to restore secret"
        echo "    Error: $(echo "$restore_response" | jq -r '.errors[]?' 2>/dev/null || echo "Unknown error")"
        return 1
    fi
}

# Function to recursively restore secrets from a directory
restore_directory() {
    local backup_dir="$1"
    local mount_path="$2"
    local current_path="$3"
    
    echo "Restoring directory: $backup_dir"
    
    # Process all JSON files in the current directory
    for backup_file in "$backup_dir"/*.json; do
        if [[ -f "$backup_file" ]]; then
            local filename=$(basename "$backup_file")
            local secret_name="${filename%.json}"
            
            if [[ -z "$current_path" ]]; then
                local secret_path="$secret_name"
            else
                local secret_path="${current_path}/${secret_name}"
            fi
            
            restore_secret "$backup_file" "$mount_path" "$secret_path"
        fi
    done
    
    # Process subdirectories
    for subdir in "$backup_dir"/*/; do
        if [[ -d "$subdir" ]]; then
            local dirname=$(basename "$subdir")
            
            if [[ -z "$current_path" ]]; then
                local new_path="$dirname"
            else
                local new_path="${current_path}/${dirname}"
            fi
            
            restore_directory "$subdir" "$mount_path" "$new_path"
        fi
    done
}

# Main restore process
echo "=== Vault Secrets Restore ==="
echo "Timestamp: $(date)"
echo "Vault Address: $VAULT_ADDR"
echo "Backup Directory: $BACKUP_DIR"
echo "Mode: $([ "$DRY_RUN" == true ] && echo "DRY RUN" || echo "LIVE RESTORE")"
echo ""

# Check if backup directory exists
if [[ ! -d "$BACKUP_DIR" ]]; then
    echo "Error: Backup directory does not exist: $BACKUP_DIR"
    exit 1
fi

# Check if VAULT_TOKEN is set
if [[ -z "$VAULT_TOKEN" ]]; then
    echo "Error: VAULT_TOKEN environment variable is not set"
    exit 1
fi

# Test Vault connection
echo "Testing Vault connection..."
if ! vault_api_call "GET" "auth/token/lookup-self" > /dev/null; then
    echo "Error: Cannot connect to Vault or token is invalid"
    exit 1
fi
echo "✓ Vault connection successful"
echo ""

# Find all mount directories in backup
echo "Discovering backup mounts..."
mount_dirs=$(find "$BACKUP_DIR" -maxdepth 1 -type d -not -path "$BACKUP_DIR" | sort)

if [[ -z "$mount_dirs" ]]; then
    echo "No backup mounts found in $BACKUP_DIR"
    exit 0
fi

echo "Found backup mounts:"
echo "$mount_dirs" | while read -r mount_dir; do
    echo "  - $(basename "$mount_dir")"
done
echo ""

# Restore each mount
echo "$mount_dirs" | while IFS= read -r mount_dir; do
    if [[ -d "$mount_dir" ]]; then
        mount_name=$(basename "$mount_dir")
        echo "Processing mount: $mount_name"
        echo "=================================="
        
        # Check if mount exists in Vault
        mount_check=$(vault_api_call "GET" "sys/mounts")
        
        if [[ $? -eq 0 ]] && echo "$mount_check" | jq -e ".data[\"${mount_name}/\"]" > /dev/null 2>&1; then
            echo "✓ Mount '$mount_name' exists in Vault"
        else
            echo "⚠ Mount '$mount_name' not found in Vault"
            if [[ "$DRY_RUN" != true ]]; then
                echo "  You may need to create the mount first:"
                echo "  vault secrets enable -path=$mount_name kv-v2"
                continue
            fi
        fi
        
        # Restore secrets from this mount
        restore_directory "$mount_dir" "$mount_name" ""
        echo ""
    fi
done

echo "=== Restore completed at: $(date) ==="

if [[ "$DRY_RUN" == true ]]; then
    echo ""
    echo "This was a dry run. No secrets were actually restored."
    echo "Run without --dry-run to perform the actual restore."
fi
