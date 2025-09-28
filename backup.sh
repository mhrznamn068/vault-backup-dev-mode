#!/bin/bash

set -e

# Configuration
VAULT_ADDR="${VAULT_ADDR:-http://localhost:8200}"
VAULT_TOKEN="${VAULT_TOKEN}"
BACKUP_DIR="/backup/vault-secrets"

# Create backup directory
mkdir -p "$BACKUP_DIR"

# Function to make API calls to Vault
vault_api_call() {
    local method="$1"
    local path="$2"
    local data="$3"
    
    local url="${VAULT_ADDR}/v1/${path}"
    
    if [[ -n "$data" ]]; then
        curl -s -X "$method" -H "X-Vault-Token: ${VAULT_TOKEN}" -d "$data" "$url"
    else
        curl -s -X "$method" -H "X-Vault-Token: ${VAULT_TOKEN}" "$url"
    fi
}

# Function to recursively backup secrets from a given path (KV v2)
backup_secrets() {
    local mount_path="$1"
    local secret_path="$2"
    local output_dir="$3"
    
    echo "Backing up secrets from path: ${mount_path}/metadata/${secret_path}"
    
    # List all items in the current path using KV v2 API
    local list_response
    list_response=$(vault_api_call "GET" "${mount_path}/metadata/${secret_path}?list=true")
    
    if [[ $? -ne 0 ]] || [[ "$list_response" == *"errors"* ]]; then
        echo "  ✗ Failed to list secrets in ${mount_path}/metadata/${secret_path}"
        return 1
    fi
    
    # Extract keys from the response
    local keys
    keys=$(echo "$list_response" | jq -r '.data.keys[]?' 2>/dev/null)
    
    if [[ -z "$keys" ]]; then
        echo "  No secrets found in ${mount_path}/metadata/${secret_path}"
        return 0
    fi
    
    # Process each key
    while IFS= read -r key; do
        if [[ -z "$key" ]]; then
            continue
        fi
        
        if [[ "$key" == */ ]]; then
            # This is a directory, recurse into it
            if [[ -z "$secret_path" ]]; then
                local sub_path="${key%/}"
            else
                local sub_path="${secret_path}/${key%/}"
            fi
            local sub_output_dir="${output_dir}/${key%/}"
            mkdir -p "$sub_output_dir"
            backup_secrets "$mount_path" "$sub_path" "$sub_output_dir"
        else
            # This is a secret, backup it
            if [[ -z "$secret_path" ]]; then
                local full_secret_path="${mount_path}/data/${key}"
            else
                local full_secret_path="${mount_path}/data/${secret_path}/${key}"
            fi
            local backup_file="${output_dir}/${key}.json"
            
            echo "  Backing up secret: $full_secret_path"
            
            # Get the secret using KV v2 API
            local secret_response
            secret_response=$(vault_api_call "GET" "$full_secret_path")
            
            if [[ $? -eq 0 ]] && [[ "$secret_response" != *"errors"* ]]; then
                echo "$secret_response" > "$backup_file"
                echo "    ✓ Successfully backed up to $backup_file"
            else
                echo "    ✗ Failed to backup $full_secret_path"
                echo "    Error: $(echo "$secret_response" | jq -r '.errors[]?' 2>/dev/null || echo "Unknown error")"
            fi
        fi
    done <<< "$keys"
}

# Function to get all KV mounts
get_kv_mounts() {
    local mounts_response
    mounts_response=$(vault_api_call "GET" "sys/mounts")
    
    if [[ $? -ne 0 ]] || [[ "$mounts_response" == *"errors"* ]]; then
        echo "Failed to get mounts from Vault"
        return 1
    fi
    
    # Extract KV mounts
    echo "$mounts_response" | jq -r '.data | to_entries[] | select(.value.type == "kv") | .key' | sed 's|/$||'
}

# Main backup process
echo "Starting Vault secrets backup using API..."
echo "Timestamp: $(date)"
echo "Vault Address: $VAULT_ADDR"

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

# Get all KV mounts and backup each one
echo "Discovering KV mounts..."
kv_mounts=$(get_kv_mounts)

if [[ -z "$kv_mounts" ]]; then
    echo "No KV mounts found"
    exit 0
fi

echo "Found KV mounts:"
echo "$kv_mounts"

# Backup each KV mount
echo "$kv_mounts" | while IFS= read -r mount; do
    if [[ -n "$mount" ]]; then
        echo ""
        echo "Processing mount: $mount"
        mount_output_dir="${BACKUP_DIR}/${mount}"
        mkdir -p "$mount_output_dir"
        # For KV v2, start with empty secret path to list from root
        backup_secrets "$mount" "" "$mount_output_dir"
    fi
done

echo ""
echo "Backup completed at: $(date)"
echo "Backup location: $BACKUP_DIR"