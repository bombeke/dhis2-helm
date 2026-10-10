"""Create an Admin user if it does not exist. Managed by the dashboard Helm chart.

    python create_admin.py ADMIN|SERVICE

The argument is the prefix of the environment variables describing the user
(ADMIN_USERNAME, SERVICE_USERNAME, ...): the chart's admin, or the SmartAI
service account. The password is read from a mounted Secret file rather than
passed to `superset fab create-admin --password ...`, which would put it in
the process's argv, or taken from an environment variable.
"""

import os
import sys
from pathlib import Path

from superset.app import create_app

prefix = sys.argv[1] if len(sys.argv) > 1 else "ADMIN"


def env(name, default=None):
    value = os.environ.get(f"{prefix}_{name}", default)
    if value is None:
        sys.exit(f"{prefix}_{name} is not set")
    return value


app = create_app()

with app.app_context():
    from superset.extensions import security_manager as sm

    username = env("USERNAME")
    password = Path(env("PASSWORD_FILE")).read_text().rstrip("\r\n")
    if not password:
        sys.exit(f"the password file of {username!r} is empty")

    user = sm.find_user(username=username)
    if user is None:
        role = sm.find_role("Admin")
        if role is None:
            sys.exit("the Admin role does not exist; `superset init` must run first")
        created = sm.add_user(
            username,
            env("FIRST_NAME", "Superset"),
            env("LAST_NAME", "Admin"),
            env("EMAIL"),
            role,
            password=password,
        )
        if not created:
            sys.exit(f"could not create user {username!r}")
        print(f"created Admin user {username!r}")
    elif env("RESET_PASSWORD", "false") == "true":
        sm.reset_password(user.id, password)
        print(f"reset the password of user {username!r}")
    else:
        print(f"user {username!r} exists; left unchanged")
