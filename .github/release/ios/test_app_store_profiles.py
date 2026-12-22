# python3 -m unittest discover -s .github/release/ios
import plistlib, unittest

import app_store_profiles as p


def profile(groups):
    ents = {"application-identifier": "TEAM.ai.rhobear.openrho"}
    if groups is not None:
        ents["com.apple.security.application-groups"] = groups
    # A real profile is the plist inside a CMS signature; bytes around it stand in for that.
    return b"\x30\x82junk" + plistlib.dumps({"Name": "x", "UUID": "u-1", "Entitlements": ents}) + b"\x00sig"


class MissingGroups(unittest.TestCase):
    def test_reads_the_plist_inside_the_signature(self):
        self.assertEqual(p.profile_plist(profile(["g"]))["UUID"], "u-1")

    def test_nothing_missing_when_the_profile_holds_every_group(self):
        self.assertEqual(p.missing_groups(profile(["group.a", "group.b"]), ["group.a"]), [])

    def test_an_empty_group_list_misses_the_group(self):
        self.assertEqual(p.missing_groups(profile([]), ["group.a"]), ["group.a"])

    def test_no_group_entitlement_misses_the_group(self):
        self.assertEqual(p.missing_groups(profile(None), ["group.a"]), ["group.a"])

    def test_no_groups_wanted_is_fine(self):
        self.assertEqual(p.missing_groups(profile(None), []), [])


class Serial(unittest.TestCase):
    def test_serials_compare_without_case_or_leading_zeros(self):
        self.assertTrue(p.same_serial("04C2AB", "4c2ab"))
        self.assertFalse(p.same_serial("4C2AB", "4C2AC"))


if __name__ == "__main__":
    unittest.main()
