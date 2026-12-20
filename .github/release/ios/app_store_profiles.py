"""Makes a fresh App Store provisioning profile for each target with the App Store Connect API.

    app_store_profiles.py <cert serial> <out dir> <bundle id>=<entitlements file> ...

Each profile is named "OpenRho <bundle id> App Store" (the name Project.swift signs with when
OPENRHO_APP_STORE_PROFILES=1) and holds the Apple Distribution certificate with that serial. The
old profile of that name is deleted first, so a capability added in the developer portal is in
the next build. Exits non-zero before the archive when a profile lacks an App Group the target's
entitlements ask for: Apple's API can't register or assign App Groups (ios/docs/releasing.md).
Reads ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH; never prints the key or a token.
"""
import base64, json, os, plistlib, sys, time, urllib.parse, urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
GROUPS = "com.apple.security.application-groups"


def profile_plist(content):
    start, end = content.index(b"<?xml"), content.index(b"</plist>") + len(b"</plist>")
    return plistlib.loads(content[start:end])


def missing_groups(content, wanted):
    have = profile_plist(content).get("Entitlements", {}).get(GROUPS, [])
    return [g for g in wanted if g not in have]


def same_serial(a, b):
    return a.upper().lstrip("0") == b.upper().lstrip("0")


def token():
    import jwt
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      open(os.environ["ASC_KEY_PATH"]).read(), algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})


def call(method, path, body=None, tok=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read() or b"{}")


def main(serial, out, pairs):
    tok = token()
    certs = call("GET", "/certificates?limit=200&filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION", tok=tok)["data"]
    cert = next((c["id"] for c in certs if same_serial(c["attributes"]["serialNumber"], serial)), None)
    if not cert:
        sys.exit(f"::error::No Apple Distribution certificate on the team has serial {serial}.")
    os.makedirs(out, exist_ok=True)
    failed = False
    for pair in pairs:
        ident, ents = pair.split("=", 1)
        wanted = plistlib.load(open(ents, "rb")).get(GROUPS, [])
        q = urllib.parse.quote(ident)
        bundle = next(b["id"] for b in call("GET", f"/bundleIds?filter[identifier]={q}&limit=200", tok=tok)["data"]
                      if b["attributes"]["identifier"] == ident)
        name = f"OpenRho {ident} App Store"
        for old in call("GET", f"/profiles?filter[name]={urllib.parse.quote(name)}&limit=200", tok=tok)["data"]:
            call("DELETE", f"/profiles/{old['id']}", tok=tok)
        made = call("POST", "/profiles", {"data": {"type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle}},
                              "certificates": {"data": [{"type": "certificates", "id": cert}]}}}}, tok=tok)["data"]
        content = base64.b64decode(made["attributes"]["profileContent"])
        with open(os.path.join(out, made["attributes"]["uuid"] + ".mobileprovision"), "wb") as f:
            f.write(content)
        lacking = missing_groups(content, wanted)
        if lacking:
            failed = True
            print(f"::error::{ident} is not in App Group {', '.join(lacking)} on the team. Register the group and "
                  f"tick it on this App ID in the developer portal (ios/docs/releasing.md); the API can't.")
        else:
            print(f"Made {name}.")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
