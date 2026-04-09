provider "aws" {
  region = var.region
}

# Default VPC
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# -------------------------------
# Security Group
# -------------------------------
resource "aws_security_group" "web_sg" {
  name = "todo-web-sg"

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# -------------------------------
# Launch Template (Amazon Linux)
# -------------------------------
resource "aws_launch_template" "app" {
  name_prefix   = "todo-template"
  image_id      = "ami-0c02fb55956c7d316" # Amazon Linux 2
  instance_type = var.instance_type
  key_name      = var.key_name

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = [aws_security_group.web_sg.id]
  }

  user_data = base64encode(<<-EOF
#!/bin/bash

# Update & install
yum update -y
yum install -y nodejs npm git nginx

# Install PM2
npm install -g pm2

cd /home/ec2-user

# Clone repo
git clone https://github.com/Rachna2005/cloud_project.git

# Backend setup
cd cloud_project/todo-web/backend
npm install

# Create .env
cat <<EOT > .env
DB_HOST=todo.cmv4wu8wsufa.us-east-1.rds.amazonaws.com
DB_USER=admin
DB_PASS=Admin123admin
DB_NAME=todo
EOT

# Start backend
pm2 start server.js
pm2 save

# Frontend setup
cp -r /home/ec2-user/cloud_project/todo-web/frontend/* /usr/share/nginx/html/

# Configure nginx
cat <<EOT > /etc/nginx/nginx.conf
events {}

http {
    server {
        listen 80;

        location / {
            root /usr/share/nginx/html;
            index index.html;
        }

        location /api/ {
            proxy_pass http://localhost:3000/;
        }
    }
}
EOT

# Start nginx
systemctl start nginx
systemctl enable nginx

EOF
  )
}

# -------------------------------
# Auto Scaling Group
# -------------------------------
resource "aws_autoscaling_group" "app_asg" {
  desired_capacity    = 2
  max_size            = 3
  min_size            = 1
  vpc_zone_identifier = data.aws_subnets.default.ids

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }
}

# -------------------------------
# Load Balancer
# -------------------------------
resource "aws_lb" "app_lb" {
  name               = "todo-lb"
  internal           = false
  load_balancer_type = "application"
  subnets            = data.aws_subnets.default.ids
  security_groups    = [aws_security_group.web_sg.id]
}

# Target Group
resource "aws_lb_target_group" "tg" {
  name     = "todo-tg"
  port     = 80
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id

  health_check {
    path = "/"
    port = "80"
  }
}

# Listener
resource "aws_lb_listener" "listener" {
  load_balancer_arn = aws_lb.app_lb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.tg.arn
  }
}

# Attach ASG to Target Group
resource "aws_autoscaling_attachment" "asg_attach" {
  autoscaling_group_name = aws_autoscaling_group.app_asg.name
  lb_target_group_arn    = aws_lb_target_group.tg.arn
}