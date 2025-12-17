#!/bin/bash

# ============== CONFIGURATION ==============
INSTANCE_NAME="express-api-vm"
ZONE="us-central1-a"          # Choose a zone close to you
MACHINE_TYPE="e2-small"
IMAGE_FAMILY="debian-12"      # Latest stable Debian as of 2025
IMAGE_PROJECT="debian-cloud"
API_PORT="3000"               # Port your Express app listens on
GIT_REPO="https://github.com/yourusername/your-express-app.git"  # Replace with your repo (or leave blank for basic example)
# ===========================================

# Create the instance with HTTP/HTTPS tags (for ports 80/443 if you add Nginx later)
echo "Creating Compute Engine instance: $INSTANCE_NAME in zone $ZONE..."
gcloud compute instances create "$INSTANCE_NAME" \
  --machine-type="$MACHINE_TYPE" \
  --zone="$ZONE" \
  --image-family="$IMAGE_FAMILY" \
  --image-project="$IMAGE_PROJECT" \
  --tags=http-server,https-server,express-api \
  --boot-disk-size=20GB \
  --scopes=https://www.googleapis.com/auth/cloud-platform

# Wait for the instance to be ready
echo "Waiting for instance to start..."
sleep 30

# Add network tag for custom port firewall rule
gcloud compute instances add-tags "$INSTANCE_NAME" \
  --zone="$ZONE" \
  --tags=express-api

# Create firewall rule to allow traffic to the API port
echo "Creating firewall rule to allow TCP:$API_PORT..."
gcloud compute firewall-rules create allow-express-port-"$API_PORT" \
  --allow=tcp:"$API_PORT" \
  --source-ranges=0.0.0.0/0 \
  --target-tags=express-api \
  --description="Allow incoming traffic to Express API on port $API_PORT"

# Get the external IP
EXTERNAL_IP=$(gcloud compute instances describe "$INSTANCE_NAME" --zone="$ZONE" --format='get(networkInterfaces[0].accessConfigs[0].natIP)')

echo "Instance created! External IP: $EXTERNAL_IP"

# Generate startup script for the VM (runs on every boot)
STARTUP_SCRIPT=$(cat <<EOF
#!/bin/bash
# Update and install essentials
apt update && apt upgrade -y
apt install -y nodejs npm git

# Install PM2 globally
npm install -g pm2

# If no Git repo provided, create a minimal Express app
if [ -z "$GIT_REPO" ]; then
  mkdir /opt/express-api && cd /opt/express-api
  npm init -y
  npm install express
  cat > server.js <<'APP'
const express = require('express');
const app = express();
const port = $API_PORT;

app.get('/', (req, res) => {
  res.send('Hello from your Express.js API on GCP Compute Engine!');
});

app.get('/health', (req, res) => {
  res.status(200).send('OK');
});

app.listen(port, () => {
  console.log(\`Express API running on port \${port}\`);
});
APP
  echo '{"scripts": {"start": "node server.js"}}' > package.json
else
  # Clone user's repo
  git clone $GIT_REPO /opt/express-api
  cd /opt/express-api
  npm install
fi

# Start (or restart) the app with PM2
cd /opt/express-api
pm2 start server.js --name "express-api" || pm2 restart "express-api"
pm2 save
pm2 startup systemd -u \$(whoami) --hp \$(echo \$HOME)
EOF
)

# Set the startup script (metadata)
echo "Setting startup script on the instance..."
gcloud compute instances add-metadata "$INSTANCE_NAME" \
  --zone="$ZONE" \
  --metadata=startup-script="$STARTUP_SCRIPT"

# Reset the instance to run the startup script immediately
echo "Resetting instance to apply startup script..."
gcloud compute instances reset "$INSTANCE_NAME" --zone="$ZONE"

echo "Setup complete!"
echo "Your Express API will be available shortly at: http://$EXTERNAL_IP:$API_PORT"
echo "Monitor logs with: gcloud compute ssh $INSTANCE_NAME --zone=$ZONE --command='pm2 logs'"
echo "Tip: For production, reserve a static external IP and set up Nginx + HTTPS."
