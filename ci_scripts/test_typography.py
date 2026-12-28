from pathlib import Path
import runpy
import unittest


checker = Path(__file__).resolve().parents[1] / "Scripts" / "check-typography.py"
violations = runpy.run_path(str(checker))["violations"]


class TypographyTests(unittest.TestCase):
    def test_disallow_local_styles_and_overrides(self):
        for modifier in [
            ".font(.system(size: 14))", ".font(\n.headline)", ".fontWeight(.medium)",
            ".appFont(16)", ".appNumber(36)", ".bold()", ".dynamicTypeSize(.small)",
            r".environment(\.dynamicTypeSize, .large)", "UIFont.systemFont(ofSize: 16)"
        ]:
            with self.subTest(modifier=modifier):
                self.assertTrue(list(violations("Features/Example.swift", modifier)))

    def test_allow_semantic_roles_and_root_setting(self):
        for path, source in [
            ("Features/Example.swift", ".appFont(.listTitle)"),
            ("Features/Example.swift", ".appNumber(.subtotal)"),
            ("ContentView.swift", ".dynamicTypeSize(fontSize.resolved(system: systemFontSize))"),
            ("DesignSystem/Typography.swift", ".font(style.font)")
        ]:
            with self.subTest(source=source):
                self.assertFalse(list(violations(path, source)))
