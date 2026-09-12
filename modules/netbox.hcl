# NetBox: the IPAM/DCIM source of truth, converged from its release tarball.
#
# NetBox is a Django application, so "install it" is four separate things that
# have to happen in order — unpack the release, write a configuration it can
# read, build the virtualenv and migrate the database, then run the WSGI service
# and its background worker. Each is a resource here, and the requisites are what
# keep them in that order on a host that converges them all in one pass.
#
# The database lives on another host: this module reads `value.db_host` and the
# `database` value's credentials, the same ones the application tier uses, so the
# netbox tier needs no datastore of its own. Redis does run locally, because it
# is NetBox's task queue rather than its store of record.
#
# Everything NetBox needs is declared here rather than split across this module
# and its profile, and that is a constraint rather than a preference: konfig
# resolves `require` and `watch` references within one document, so a unit here
# cannot order itself after a service declared in the tier profile. Redis and
# cron are dependencies of this module, so they belong in it.

# NetBox's task queue and cache. Not its store of record — that is PostgreSQL on
# another host — which is why this one is local and disposable.
package "redis-server" {
  ensure = "present"
}

service "redis-server" {
  ensure  = "running"
  enabled = true
  require = [
    package.redis-server,
  ]
}

package "python3-venv" {
  ensure = "present"
}

package "python3-dev" {
  ensure = "present"
}

package "build-essential" {
  ensure = "present"
}

# libpq for psycopg, the xml/xslt/ffi/ssl/zlib headers for the wheels NetBox
# builds from source. Without these `upgrade.sh` fails partway through pip,
# which leaves a venv that exists but cannot import netbox — an install that
# looks converged and is not.
package "libpq-dev" {
  ensure = "present"
}

package "libxml2-dev" {
  ensure = "present"
}

package "libxslt1-dev" {
  ensure = "present"
}

package "libffi-dev" {
  ensure = "present"
}

package "libssl-dev" {
  ensure = "present"
}

package "zlib1g-dev" {
  ensure = "present"
}

# The service account NetBox runs as. nologin because nothing should be able to
# log in as it: the only things that run as netbox are the two units below and
# the housekeeping cron entry, all started by systemd or cron rather than by a
# shell.
group "netbox" {
  ensure = "present"
}

user "netbox" {
  ensure = "present"
  shell  = "/usr/sbin/nologin"
  home   = "/opt/netbox"
  require = [
    group.netbox,
  ]
}

# NetBox publishes no built artifact — only GitHub's generated source tarball —
# so `source` points at the tag and `sha256` is what makes that trustworthy.
#
# The digest is a fleet-wide value rather than one of the per-architecture blocks
# in konfig.hcl, because NetBox is pure Python: one tarball serves amd64 and
# arm64 alike, and `source` interpolates no `${arch}`. That is the same reasoning
# the arch-split values are built on, arriving at the opposite answer — those
# exist because one digest *cannot* cover two architectures, and here it can.
archive "netbox" {
  source  = "https://github.com/netbox-community/netbox/archive/refs/tags/v${params.version}.tar.gz"
  path    = "/opt/netbox"
  sha256  = "${value.netbox_sha256}"
  creates = "/opt/netbox/netbox-${params.version}/netbox/manage.py"
}

file "netbox_config_directory" {
  path   = "/etc/netbox"
  ensure = "directory"
  mode   = "0750"
  owner  = "root"
  group  = "netbox"
  require = [
    group.netbox,
  ]
}

# SECRET_KEY is generated on the host and never enters this repository.
#
# The database password below is read from a value, which is this repository's
# documented convention and is sealable with `konfig seal`. A Django SECRET_KEY
# is different in kind: it signs sessions and password-reset tokens, it is worth
# nothing to an operator to know, and it does not need to be the same on two
# hosts. So the better place for it is a file the host makes for itself.
#
# `creates` is what makes that safe to converge repeatedly. Without it every run
# would mint a new key and invalidate every session on the host; with it the
# command runs once and the key survives until somebody deletes the file. umask
# keeps the key unreadable between the redirect creating it and chown running.
command "netbox_secret_key" {
  run     = "umask 027 && head -c 50 /dev/urandom | base64 | head -c 50 > /etc/netbox/secret_key && chown root:netbox /etc/netbox/secret_key"
  creates = "/etc/netbox/secret_key"
  require = [
    file.netbox_config_directory,
    user.netbox,
  ]
}

# 0640 root:netbox — the database password is in this file, so netbox reads it
# and nothing else on the host does.
file "netbox_configuration" {
  path  = "/opt/netbox/netbox-${params.version}/netbox/netbox/configuration.py"
  mode  = "0640"
  owner = "root"
  group = "netbox"
  require = [
    archive.netbox,
    command.netbox_secret_key,
    user.netbox,
  ]
  content = <<-EOT
    # managed by konfig
    ALLOWED_HOSTS = ["*"]

    DATABASE = {
        "NAME": "${value.netbox_db_name}",
        "USER": "${value.db_app_user}",
        "PASSWORD": "${value.db_app_password}",
        "HOST": "${value.db_host}",
        "PORT": "",
        "CONN_MAX_AGE": 300,
    }

    REDIS = {
        "tasks": {
            "HOST": "localhost",
            "PORT": 6379,
            "DATABASE": 0,
            "SSL": False,
        },
        "caching": {
            "HOST": "localhost",
            "PORT": 6379,
            "DATABASE": 1,
            "SSL": False,
        },
    }

    # Read rather than embedded: the host generates this and konfig never sees it.
    with open("/etc/netbox/secret_key") as handle:
        SECRET_KEY = handle.read().strip()

    DEBUG = False
    TIME_ZONE = "${value.timezone}"
  EOT
}

file "netbox_gunicorn_config" {
  path = "/opt/netbox/netbox-${params.version}/gunicorn.py"
  mode = "0644"
  require = [
    archive.netbox,
  ]
  content = <<-EOT
    # managed by konfig
    bind = "0.0.0.0:${params.port}"
    workers = ${params.workers}
    threads = 3
    timeout = 120
    max_requests = 5000
    max_requests_jitter = 500
  EOT
}

# NetBox writes into these three at runtime, and the tarball unpacks them owned
# by root. Left that way, uploads, custom scripts, and report output all fail as
# permission errors from a service that otherwise starts cleanly.
command "netbox_runtime_ownership" {
  run = "chown -R netbox:netbox /opt/netbox/netbox-${params.version}/netbox/media /opt/netbox/netbox-${params.version}/netbox/reports /opt/netbox/netbox-${params.version}/netbox/scripts"
  on_changes = [
    archive.netbox,
  ]
  require = [
    user.netbox,
  ]
}

# upgrade.sh is NetBox's own installer: it builds the virtualenv, installs the
# pinned requirements, runs the migrations, and collects static files. It is the
# one step here that is neither declarative nor quick, so it is bound to the two
# things that actually invalidate it — a new release, or a changed configuration
# — rather than run on every converge.
#
# It routinely takes several minutes. The agent's command timeout is 15 minutes
# by default; a slow or constrained host may need KONFIG_COMMAND_TIMEOUT raised.
command "netbox_upgrade" {
  run = "/opt/netbox/netbox-${params.version}/upgrade.sh"
  on_changes = [
    archive.netbox,
    file.netbox_configuration,
  ]
  require = [
    package.python3-venv,
    package.python3-dev,
    package.build-essential,
    package.libpq-dev,
    package.libxml2-dev,
    package.libxslt1-dev,
    package.libffi-dev,
    package.libssl-dev,
    package.zlib1g-dev,
    command.netbox_runtime_ownership,
  ]
}

# systemd_unit rather than the file/daemon-reload/service trio the other
# documents here spell out by hand: a unit file is a systemd concept, and this
# resource owns the reload that makes a changed unit take effect. Written that
# way there is no reload to forget, and no window where systemd runs the old
# unit while the report reads converged.
systemd_unit "netbox" {
  ensure  = "present"
  enabled = true
  state   = "started"
  require = [
    command.netbox_upgrade,
    file.netbox_gunicorn_config,
    service.redis-server,
  ]
  content = <<-EOT
    [Unit]
    Description=NetBox WSGI service
    Documentation=https://docs.netbox.dev/
    After=network-online.target redis-server.service
    Wants=network-online.target
    Requires=redis-server.service

    [Service]
    Type=simple
    User=netbox
    Group=netbox
    WorkingDirectory=/opt/netbox/netbox-${params.version}/netbox
    ExecStart=/opt/netbox/netbox-${params.version}/venv/bin/gunicorn --config /opt/netbox/netbox-${params.version}/gunicorn.py netbox.wsgi
    Restart=on-failure
    RestartSec=30
    PrivateTmp=yes

    [Install]
    WantedBy=multi-user.target
  EOT
}

# The background worker. NetBox defers webhooks, scheduled jobs, and report runs
# to this queue, so without it those silently never execute while the web
# interface stays perfectly healthy — which is why it is a declared unit rather
# than something started by hand.
systemd_unit "netbox-rq" {
  ensure  = "present"
  enabled = true
  state   = "started"
  require = [
    command.netbox_upgrade,
    service.redis-server,
  ]
  content = <<-EOT
    [Unit]
    Description=NetBox request queue worker
    Documentation=https://docs.netbox.dev/
    After=network-online.target redis-server.service
    Wants=network-online.target
    Requires=redis-server.service

    [Service]
    Type=simple
    User=netbox
    Group=netbox
    WorkingDirectory=/opt/netbox/netbox-${params.version}/netbox
    ExecStart=/opt/netbox/netbox-${params.version}/venv/bin/python3 /opt/netbox/netbox-${params.version}/netbox/manage.py rqworker high default low
    Restart=on-failure
    RestartSec=30
    PrivateTmp=yes

    [Install]
    WantedBy=multi-user.target
  EOT
}

# The housekeeping entry below needs a crontab to be written into and a daemon
# to read it. The baseline profile installs neither, so the module that declares
# the entry installs both.
package "cron" {
  ensure = "present"
}

service "cron" {
  ensure  = "running"
  enabled = true
  require = [
    package.cron,
  ]
}

# NetBox's own maintenance job: expires sessions, trims changelog entries past
# their retention, and clears orphaned files. Upstream ships it as a cron entry,
# and konfig owns this one by name so it can be changed or removed from here.
cron "netbox_housekeeping" {
  ensure   = "present"
  schedule = "10 1 * * *"
  command  = "/opt/netbox/netbox-${params.version}/venv/bin/python3 /opt/netbox/netbox-${params.version}/netbox/manage.py housekeeping >> /var/log/netbox-housekeeping.log 2>&1"
  user     = "netbox"
  require = [
    systemd_unit.netbox,
    service.cron,
  ]
}

beacon "netbox_down" {
  type    = "service"
  service = "netbox"
}

beacon "netbox_rq_down" {
  type    = "service"
  service = "netbox-rq"
}
