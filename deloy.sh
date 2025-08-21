set -e

echo "=== EC2 Management Backend Deployment ==="

# Update system
echo "Updating system packages..."
sudo apt update && sudo apt upgrade -y

# Install required system packages
echo "Installing system dependencies..."
sudo apt install -y python3 python3-pip python3-venv nginx certbot python3-certbot-nginx ufw git htop curl

# Create application directory
echo "Setting up application directory..."
sudo mkdir -p /home/ubuntu/ec2-manager
sudo chown ubuntu:ubuntu /home/ubuntu/ec2-manager
cd /home/ubuntu/ec2-manager

# Create virtual environment
echo "Creating Python virtual environment..."
python3 -m venv venv
source venv/bin/activate

# Install Python dependencies
echo "Installing Python dependencies..."
pip install --upgrade pip
pip install -r requirements.txt

# Create log directories
echo "Setting up logging..."
sudo mkdir -p /var/log
sudo touch /var/log/ec2-manager.log
sudo touch /var/log/ec2-manager-access.log
sudo touch /var/log/ec2-manager-error.log
sudo chown ubuntu:ubuntu /var/log/ec2-manager*.log

# Create SSH key directory
echo "Setting up SSH configuration..."
mkdir -p /home/ubuntu/.ssh
chmod 700 /home/ubuntu/.ssh

# Set up systemd service
echo "Configuring systemd service..."
sudo cp ec2-manager.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable ec2-manager

# Configure Nginx
echo "Configuring Nginx..."
sudo cp ec2-manager-nginx.conf /etc/nginx/sites-available/ec2-manager
sudo ln -sf /etc/nginx/sites-available/ec2-manager /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default

# Generate DH parameters for SSL
echo "Generating DH parameters..."
sudo openssl dhparam -out /etc/nginx/dhparam.pem 2048

# Configure firewall
echo "Configuring firewall..."
sudo ufw --force enable
sudo ufw allow ssh
sudo ufw allow 'Nginx Full'
sudo ufw allow 5000  # Allow direct access to Flask app if needed

# Test Nginx configuration
echo "Testing Nginx configuration..."
sudo nginx -t

# Get SSL certificate (you'll need to run this manually with your domain)
echo "Setting up SSL certificate..."
echo "Run this command manually with your domain:"
echo "sudo certbot --nginx -d your-domain.com"

# Start services
echo "Starting services..."
sudo systemctl start nginx
sudo systemctl enable nginx
sudo systemctl start ec2-manager

# Create sample configuration files
echo "Creating sample configuration..."
cat > config.py << EOF
import os

class Config:
    AWS_ACCESS_KEY_ID = os.environ.get('AWS_ACCESS_KEY_ID')
    AWS_SECRET_ACCESS_KEY = os.environ.get('AWS_SECRET_ACCESS_KEY')
    AWS_REGION = os.environ.get('AWS_REGION', 'us-east-1')
    SSH_USERNAME = os.environ.get('SSH_USERNAME', 'ubuntu')
    SSH_KEY_PATH = os.environ.get('SSH_KEY_PATH', '/home/ubuntu/.ssh/ec2-key.pem')
    SERVER_PATH = os.environ.get('SERVER_PATH', '/home/ubuntu/server')
    CLIENT_PATH = os.environ.get('CLIENT_PATH', '/home/ubuntu/client')
    LOG_PATH = os.environ.get('LOG_PATH', '/home/ubuntu/logs')
    DEBUG = os.environ.get('FLASK_DEBUG', 'False').lower() == 'true'
    SECRET_KEY = os.environ.get('SECRET_KEY', 'dev-key-change-in-production')
EOF

# Create monitoring script
cat > monitor.sh << 'EOF'
#!/bin/bash
# Simple monitoring script for EC2 Manager

echo "=== EC2 Manager Status ==="
echo "Service Status:"
sudo systemctl status ec2-manager --no-pager -l

echo -e "\n=== Process Status ==="
ps aux | grep -E "(gunicorn|nginx)" | grep -v grep

echo -e "\n=== Port Status ==="
sudo netstat -tlnp | grep -E ":(80|443|5000)"

echo -e "\n=== Recent Logs ==="
echo "Application Logs:"
tail -n 10 /var/log/ec2-manager.log

echo -e "\nNginx Access Logs:"
tail -n 5 /var/log/nginx/ec2-manager-access.log

echo -e "\nNginx Error Logs:"
tail -n 5 /var/log/nginx/ec2-manager-error.log

echo -e "\n=== Disk Usage ==="
df -h /

echo -e "\n=== Memory Usage ==="
free -h
EOF

chmod +x monitor.sh

# Create backup script
cat > backup.sh << 'EOF'
#!/bin/bash
# Backup script for EC2 Manager

BACKUP_DIR="/home/ubuntu/backups"
DATE=$(date +%Y%m%d_%H%M%S)

mkdir -p $BACKUP_DIR

echo "Creating backup: ec2-manager_$DATE.tar.gz"

tar -czf "$BACKUP_DIR/ec2-manager_$DATE.tar.gz" \
    --exclude="venv" \
    --exclude="*.pyc" \
    --exclude="__pycache__" \
    /home/ubuntu/ec2-manager

# Keep only last 7 backups
ls -t $BACKUP_DIR/ec2-manager_*.tar.gz | tail -n +8 | xargs -r rm

echo "Backup completed: $BACKUP_DIR/ec2-manager_$DATE.tar.gz"
ls -lh $BACKUP_DIR/
EOF

chmod +x backup.sh

# Create update script
cat > update.sh << 'EOF'
#!/bin/bash
# Update script for EC2 Manager

set -e

echo "=== Updating EC2 Manager ==="

# Stop services
echo "Stopping services..."
sudo systemctl stop ec2-manager

# Backup current version
echo "Creating backup..."
./backup.sh

# Update code (if using git)
echo "Updating code..."
# git pull origin main

# Update Python dependencies
echo "Updating dependencies..."
source venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt

# Restart services
echo "Restarting services..."
sudo systemctl start ec2-manager
sudo systemctl reload nginx

# Check status
echo "Checking status..."
sleep 5
sudo systemctl status ec2-manager --no-pager
curl -k https://localhost/api/health

echo "Update completed successfully!"
EOF

chmod +x update.sh

echo "=== Deployment Complete ==="
echo ""
echo "Next steps:"
echo "1. Copy your EC2 private key to /home/ubuntu/.ssh/ec2-key.pem"
echo "2. Set proper permissions: chmod 600 /home/ubuntu/.ssh/ec2-key.pem"
echo "3. Edit .env file with your AWS credentials"
echo "4. Replace 'your-domain.com' in Nginx config with your actual domain"
echo "5. Run: sudo certbot --nginx -d your-domain.com"
echo "6. Test the deployment: curl https://your-domain.com/api/health"
echo ""
echo "Useful commands:"
echo "- Check status: ./monitor.sh"
echo "- View logs: journalctl -u ec2-manager -f"
echo "- Restart service: sudo systemctl restart ec2-manager"
echo "- Update: ./update.sh"
echo "- Backup: ./backup.sh"