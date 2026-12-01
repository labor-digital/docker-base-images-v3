#!/bin/bash

# Load global aliases
source /root/.bashrc

# Read environment if possible
source /opt/readEnv.sh

# Initialize volume directory permissions (the app runs as node and must be able to write there)
ensure_perms /var/www/html_data
ensure_perms /var/www/logs

# Used as a hook to run the bootstrap script of our dev container
if [ -f "/opt/dev/bootstrap.sh" ]; then
  source /opt/dev/bootstrap.sh
fi

# Run project specific bootstrap if required (still as root, e.g. to edit /etc/hosts)
if [ -f "/opt/project/bootstrap.sh" ]; then
  source /opt/project/bootstrap.sh
fi

# Set the correct permissions for the files
set_permissions

# Run the main process as the node user, as v2 did through its sudo wrapper (production has no sudo).
# runuser sets HOME, USER and LOGNAME for node and keeps the rest of the environment (Doppler secrets).
exec runuser -u node -- npm run "${APP_RUN_SCRIPT:-start}"
