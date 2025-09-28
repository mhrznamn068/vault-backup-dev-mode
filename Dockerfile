FROM ubuntu:22.04

# Install dependencies
RUN apt-get update && \
    apt-get install -y wget gnupg lsb-release ca-certificates && \
    rm -rf /var/lib/apt/lists/*

# Add HashiCorp GPG key
RUN wget -O- https://apt.releases.hashicorp.com/gpg | gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg

# Add HashiCorp repo
RUN echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
    > /etc/apt/sources.list.d/hashicorp.list

# Install curl, jq (Vault CLI not needed for API approach)
RUN apt-get update && apt-get install -y curl jq && rm -rf /var/lib/apt/lists/*

# Copy scripts
COPY backup.sh backup.sh
COPY restore.sh restore.sh
RUN chmod +x backup.sh restore.sh

# Create backup directory
RUN mkdir -p /backup/vault-secrets
