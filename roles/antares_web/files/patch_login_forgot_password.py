#!/usr/bin/env python3
"""Add a "Forgot password?" link under the login form of the web application.

Antares-Web has no page for a forgotten password: its accounts come from
Keycloak through the external_auth connector, and the page that mails a new
link is Keycloak's own. A member who forgot their password has no way to find
it from the login form, the only page of the platform they know. The link goes
there, in the same tab: it is a plain anchor to a path outside the router.

Usage: patch_login_forgot_password.py <login/index.tsx> <url> <label>

Run against a fresh checkout (the play resets it on every run). Every edit is
an exact match that must be found once, so a change upstream stops the build
with the name of what moved instead of shipping a half-patched file.
"""
import json
import re
import sys

path, url, label = sys.argv[1:4]
src = open(path, encoding="utf-8").read()


def once(old, new, text, regex=False):
    count = len(re.findall(old, text, flags=re.S)) if regex else text.count(old)
    if count != 1:
        sys.exit(f"{path}: expected exactly one match of {old!r}, found {count}. "
                 "The file changed upstream: adapt roles/antares_web/files/"
                 "patch_login_forgot_password.py or empty "
                 "antarest_login_forgot_password_url.")
    return re.sub(old, new, text, flags=re.S) if regex else text.replace(old, new)


# A Link of another library imported under the same name would clash.
if re.search(r"\bLink\b", src):
    sys.exit(f"{path}: already uses the name Link. Adapt "
             "roles/antares_web/files/patch_login_forgot_password.py.")

src = once(r'import \{ ([^}]*) \} from "@mui/material";',
           lambda m: 'import { ' + m.group(1) + ', Link } from "@mui/material";',
           src, regex=True)

# Under the form, below its Sign in button. The values go in as JavaScript
# string literals, so that any character of the inventory survives JSX.
src = once("        </Form>\n",
           "        </Form>\n"
           '        <Box sx={{ display: "flex", justifyContent: "center", mt: 1 }}>\n'
           f"          <Link href={{{json.dumps(url)}}} variant=\"body2\" underline=\"hover\">\n"
           f"            {{{json.dumps(label)}}}\n"
           "          </Link>\n"
           "        </Box>\n", src)

open(path, "w", encoding="utf-8").write(src)
print(f"patched {path}")
