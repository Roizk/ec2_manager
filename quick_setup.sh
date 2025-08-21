#!/bin/bash

# Quick Setup Script for EC2 Manager
# Run this on your Ubuntu EC2 instance

set -e

echo "=== EC2 Management System Quick Setup ==="

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to prompt for input
prompt_input() {
    local prompt_text="$1"
    local var_name="$2"
    local default_value="$3"
    
    if [ -n "$default_value" ]; then
        read -p "$prompt_text [$default_value]: " input_value
        eval "$var_name=\"${input_value:-$default_value}\""
    else
        read -p "$prompt_text: " input_value
        eval "$var_name=\"$input_value\""
    fi
}

# Check if running as ubuntu user
if [ "$USER" != "ubuntu" ]; then
    print_error "Please run this script as the ubuntu user"
    exit 1
fi

# Update system
print_status "Updating system packages..."
sudo apt update && sudo apt upgrade -y

# Install required system packages
print_status "Installing system dependencies..."
sudo apt install -y python3 python3-pip python3-venv nginx ufw git htop curl

# Create application directory
print_status "Setting up application directory..."
mkdir -p /home/ubuntu/ec2-manager
cd /home/ubuntu/ec2-manager

# Collect user input
print_status "Please provide your AWS configuration:"
prompt_input "AWS Access Key ID" AWS_ACCESS_KEY_ID
prompt_input "AWS Secret Access Key" AWS_SECRET_ACCESS_KEY
prompt_input "AWS Region" AWS_REGION "us-east-1"
prompt_input "SSH Username for target instances" SSH_USERNAME "ubuntu"
prompt_input "Path to SSH private key" SSH_KEY_PATH "/home/ubuntu/.ssh/ec2-key.pem"
prompt_input "Server path on target instances" SERVER_PATH "/home/ubuntu/server"
prompt_input "Client path on target instances" CLIENT_PATH "/home/ubuntu/client"

# Create environment file
print_status "Creating environment configuration..."
cat > .env << EOF
AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID
AWS_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY
AWS_REGION=$AWS_REGION
SSH_USERNAME=$SSH_USERNAME
SSH_KEY_PATH=$SSH_KEY_PATH
SERVER_PATH=$SERVER_PATH
CLIENT_PATH=$CLIENT_PATH
LOG_PATH=/home/ubuntu/logs
FLASK_DEBUG=false
FLASK_ENV=production
PORT=5000
EOF

# Create requirements.txt
print_status "Creating requirements file..."
cat > requirements.txt << EOF
Flask==2.3.3
Flask-CORS==4.0.0
boto3==1.34.34
paramiko==3.4.0
botocore==1.34.34
gunicorn==21.2.0
EOF

# Create virtual environment and install dependencies
print_status "Creating Python virtual environment..."
python3 -m venv venv
source venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt

# Create the main application file (this will be large, so we'll create it)
print_status "Creating main application file..."
cat > app.py << 'EOF'
# Note: The actual app.py content should be copied here
# For now, creating a minimal version for testing

from flask import Flask, jsonify
from flask_cors import CORS
import os

app = Flask(__name__)
CORS(app)

@app.route('/api/health', methods=['GET'])
def health_check():
    return jsonify({
        'status': 'healthy',
        'message': 'EC2 Manager is running',
        'version': '1.0.0'
    })

@app.route('/api/test', methods=['GET'])
def test_endpoint():
    return jsonify({
        'message': 'Test endpoint working',
        'aws_configured': bool(os.environ.get('AWS_ACCESS_KEY_ID')),
        'environment': os.environ.get('FLASK_ENV', 'development')
    })

if __name__ == '__main__':
    port = int(os.environ.get('PORT', 5000))
    app.run(host='0.0.0.0', port=port, debug=False)
EOF

print_warning "Please replace app.py content with the actual application code provided in your documents"

# Create SSH directory and setup
print_status "Setting up SSH configuration..."
mkdir -p /home/ubuntu/.ssh
chmod 700 /home/ubuntu/.ssh

print_warning "Please copy your EC2 private key to $SSH_KEY_PATH"
print_warning "Run: chmod 600 $SSH_KEY_PATH after copying the key"

# Create log directories
print_status "Setting up logging..."
sudo mkdir -p /var/log
sudo touch /var/log/ec2-manager.log
sudo touch /var/log/ec2-manager-access.log
sudo touch /var/log/ec2-manager-error.log
sudo chown ubuntu:ubuntu /var/log/ec2-manager*.log

# Create systemd service file
print_status "Creating systemd service..."
sudo tee /etc/systemd/system/ec2-manager.service > /dev/null << EOF
[Unit]
Description=EC2 Management Backend
After=network.target

[Service]
Type=simple
User=ubuntu
Group=ubuntu
WorkingDirectory=/home/ubuntu/ec2-manager
Environment=PYTHONPATH=/home/ubuntu/ec2-manager
Environment=FLASK_APP=app.py
Environment=FLASK_ENV=production
EnvironmentFile=/home/ubuntu/ec2-manager/.env
ExecStart=/home/ubuntu/ec2-manager/venv/bin/python app.py
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Create Nginx configuration
print_status "Configuring Nginx..."
sudo tee /etc/nginx/sites-available/ec2-manager > /dev/null << EOF
server {
    listen 80;
    server_name _;

    # Security Headers
    add_header X-Content-Type-Options nosniff;
    add_header X-Frame-Options DENY;
    add_header X-XSS-Protection "1; mode=block";

    # Logging
    access_log /var/log/nginx/ec2-manager-access.log;
    error_log /var/log/nginx/ec2-manager-error.log;

    # API Backend
    location /api/ {
        proxy_pass http://127.0.0.1:5000;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto http;
        proxy_connect_timeout 60s;
        proxy_read_timeout 120s;
        proxy_send_timeout 120s;
        proxy_buffering off;
    }

    # Health check endpoint
    location /health {
        access_log off;
        proxy_pass http://127.0.0.1:5000/api/health;
    }

    # Default location
    location / {
        return 200 'EC2 Manager API is running. Use /api/ endpoints.';
        add_header Content-Type text/plain;
    }
}
EOF

# Enable Nginx site
sudo ln -sf /etc/nginx/sites-available/ec2-manager /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default

# Test Nginx configuration
sudo nginx -t

# Configure firewall
print_status "Configuring firewall..."
sudo ufw --force enable
sudo ufw allow ssh
sudo ufw allow 80
sudo ufw allow 443
sudo ufw allow 5000

# Create management scripts
print_status "Creating management scripts..."

# Monitor script
cat > monitor.sh << 'EOF'
#!/bin/bash
echo "=== EC2 Manager Status ==="
echo "Service Status:"
sudo systemctl status ec2-manager --no-pager -l

echo -e "\nProcess Status:"
ps aux | grep -E "(python|nginx)" | grep -v grep

echo -e "\nPort Status:"
sudo netstat -tlnp | grep -E ":(80|5000)"

echo -e "\nRecent Logs:"
tail -n 10 /var/log/ec2-manager.log 2>/dev/null || echo "No logs yet"

echo -e "\nDisk Usage:"
df -h /

echo -e "\nMemory Usage:"
free -h
EOF
chmod +x monitor.sh

# Start script
cat > start.sh << 'EOF'
#!/bin/bash
echo "Starting EC2 Manager..."
sudo systemctl start ec2-manager
sudo systemctl start nginx
echo "Services started. Check status with ./monitor.sh"
EOF
chmod +x start.sh

# Stop script
cat > stop.sh << 'EOF'
#!/bin/bash
echo "Stopping EC2 Manager..."
sudo systemctl stop ec2-manager
echo "EC2 Manager stopped"
EOF
chmod +x stop.sh

# Restart script
cat > restart.sh << 'EOF'
#!/bin/bash
echo "Restarting EC2 Manager..."
sudo systemctl restart ec2-manager
sudo systemctl reload nginx
echo "Services restarted"
EOF
chmod +x restart.sh

# Test script
cat > test.sh << 'EOF'
#!/bin/bash
echo "Testing EC2 Manager..."

echo "1. Testing health endpoint:"
curl -s http://localhost:5000/api/health | python3 -m json.tool 2>/dev/null || echo "Direct connection failed"

echo -e "\n2. Testing via Nginx:"
curl -s http://localhost/api/health | python3 -m json.tool 2>/dev/null || echo "Nginx proxy failed"

echo -e "\n3. Testing test endpoint:"
curl -s http://localhost/api/test | python3 -m json.tool 2>/dev/null || echo "Test endpoint failed"

echo -e "\n4. Service status:"
sudo systemctl is-active ec2-manager || echo "Service not running"
EOF
chmod +x test.sh

# Enable and start services
print_status "Starting services..."
sudo systemctl daemon-reload
sudo systemctl enable ec2-manager
sudo systemctl enable nginx

# Start services
sudo systemctl start nginx
sudo systemctl start ec2-manager

# Wait a moment for services to start
sleep 5

print_status "Setup completed!"

echo ""
echo "=== Setup Summary ==="
echo "✓ System packages installed"
echo "✓ Python environment created"
echo "✓ Application structure created"
echo "✓ Systemd service configured"
echo "✓ Nginx configured"
echo "✓ Firewall configured"
echo "✓ Management scripts created"
echo ""

print_warning "IMPORTANT NEXT STEPS:"
echo "1. Replace app.py with the actual application code from your documents"
echo "2. Copy your EC2 private key to: $SSH_KEY_PATH"
echo "3. Set key permissions: chmod 600 $SSH_KEY_PATH"
echo "4. Restart the service: ./restart.sh"
echo "5. Test the deployment: ./test.sh"
echo ""

print_status "Useful commands:"
echo "  ./monitor.sh    - Check system status"
echo "  ./start.sh      - Start services"
echo "  ./stop.sh       - Stop services"
echo "  ./restart.sh    - Restart services"
echo "  ./test.sh       - Test the API"
echo ""

# Show current status
print_status "Current service status:"
sudo systemctl status ec2-manager --no-pager -l | head -10

# Test basic connectivity
print_status "Testing basic connectivity..."
if curl -s http://localhost/api/health > /dev/null; then
    print_status "✓ Service is responding"
else
    print_warning "⚠ Service may not be responding correctly"
fi

echo ""
print_status "Setup complete! Check the status with: ./monitor.sh"