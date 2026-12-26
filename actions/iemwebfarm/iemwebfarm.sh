#!/bin/bash
#  Get a IEM Webfarm node ready for action
#  Requires: micromamba to have been run
#

set -x
set -e

sudo mkdir /opt/iemwebfarm
sudo git clone https://github.com/akrherz/iemwebfarm.git /opt/iemwebfarm

sudo apt-get update
sudo apt-get install apache2 php-fpm php-mapscript-ng

# Enable mapscript to auto load
sudo phpenmod mapscript-ng

# Ensure that /opt/miniconda3 is a thing and sym links to /home/runner/micromamba
if [ ! -d "/opt/miniconda3" ]; then
    sudo ln -s /home/runner/micromamba /opt/miniconda3
fi

# conda-forge has a mod_wsgi that should work, with some goosing to
# LD_PRELOAD done in akrherz/iemwebfarm repo
# Avoid requiring shell activation in CI: install into the `prod` env directly
mamba install -y -n prod mod_wsgi
sudo cp /opt/iemwebfarm/apache_conf.d/mod_wsgi.conf /etc/apache2/sites-enabled/
# Need to explicitly tell mod_wsgi where to look for socket placement
echo "WSGISocketPrefix /var/run/apache2/wsgi" | sudo tee -a /etc/apache2/sites-enabled/mod_wsgi.conf > /dev/null;
# Add default .wsgi handler for the test below
echo "AddHandler wsgi-script .wsgi" | sudo tee -a /etc/apache2/sites-enabled/mod_wsgi.conf > /dev/null;
# This may be a requirement for mod-wsgi to properly find python tooling?
echo "export PATH=/opt/miniconda3/envs/prod/bin:$PATH" | sudo tee -a /etc/apache2/envvars > /dev/null
# Newer PROJ needs this
echo "export PROJ_LIB=/opt/miniconda3/envs/prod/share/proj" | sudo tee -a /etc/apache2/envvars > /dev/null
MOD_WSGI_SO=$(find /opt/miniconda3/envs/prod -type f -name 'mod_wsgi*.so')
echo "$MOD_WSGI_SO"
# Need to load the .so file via the full path as symlinks cause grief
echo "LoadModule wsgi_module $MOD_WSGI_SO" | sudo tee -a /etc/apache2/mods-enabled/wsgi.load > /dev/null;
echo "WSGIApplicationGroup %{GLOBAL}" | sudo tee -a /etc/apache2/mods-enabled/wsgi.load > /dev/null;

# Needed for apache config settings
sudo cp /opt/iemwebfarm/apache_conf.d/00000common.conf /etc/apache2/sites-enabled/
# Needed for the 404 handler
sudo cp /opt/iemwebfarm/apache_conf.d/iemwebfarm.conf /etc/apache2/sites-enabled/
sudo cp /opt/iemwebfarm/php-fpm.d/00-iem.conf /etc/php/8.5/fpm/pool.d/
# Enable ExecCGI on /var/www/html so that we can test CGI scripts
sudo cp webtest/docroot.conf /etc/apache2/conf-enabled/
sudo mkdir -p /etc/systemd/system/apache2.service.d
sudo cp systemd/apache2_override.conf /etc/systemd/system/apache2.service.d/override.conf
sudo systemctl daemon-reload

# Setup the /mesonet directory for runner usage
sudo mkdir /mesonet
sudo chown runner /mesonet
sudo mkdir -p /mesonet/www/logs

# Ensure the home directory can be seen by apache
chmod 755 "$HOME"

# Configure apache
sudo a2enmod headers rewrite proxy proxy_http proxy_balancer ssl lbmethod_byrequests cgi expires authz_groupfile
sudo a2enmod proxy_fcgi setenvif
sudo a2enconf php8.5-fpm

# The GitHub Actions outbound proxy may listen on 127.0.0.2:443.
if ! sudo grep -Eq '^[[:space:]]*Listen[[:space:]]+443[[:space:]]*$' /etc/apache2/ports.conf; then
    echo "Expected a default HTTPS listener in /etc/apache2/ports.conf" >&2
    exit 1
fi
sudo sed -i 's/^[[:space:]]*Listen[[:space:]]\+443[[:space:]]*$/Listen 127.0.0.1:443/' /etc/apache2/ports.conf

# allow vhosts
sudo a2dissite 000-default.conf

# Create tmp folder for matplotlib
sudo mkdir -p /var/cache/matplotlib
sudo chown www-data /var/cache/matplotlib

if sudo systemctl restart apache2; then
    :
else
    status=$?
    echo "Apache restart failed; collecting service and listening socket diagnostics" >&2
    sudo systemctl status apache2 --no-pager -l || echo "Apache service status unavailable or failed" >&2
    sudo journalctl -u apache2 --no-pager -n 100 || echo "Failed to read Apache journal" >&2
    sudo ss -ltnp || echo "Failed to list listening sockets" >&2
    exit "$status"
fi
sudo systemctl restart php8.5-fpm

# Write a simple PHP script into the web root and ensure that we can access it
# We use phtml to ensure we allow this type of script
sudo cp webtest/info.phtml /var/www/html/info.phtml
result=$(curl  http://localhost/info.phtml)
if [ "$result" != "2" ]; then
    echo "Failed to get expected result '$result' from PHP script"
    sudo cat /var/log/apache2/error.log
    exit 1
fi

# Write a simple mod_wsgi app and ensure that we can access it
sudo cp webtest/app.wsgi /var/www/html/app.wsgi
result=$(curl  http://localhost/app.wsgi)
if [ "$result" != "Hello, World!" ]; then
    echo "Failed to get expected result '$result' from WSGI app"
    sudo cat /var/log/apache2/error.log
    exit 1
fi

