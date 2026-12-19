# Provenance and reuse policy

## Baseline

- Product: OpenRho Mobile.
- Upstream: `anomalyco/opencode-mobile`.
- Exact imported revision: `350bbfede47ba0e46a05ab77c1156fbc23cb4ef8`.
- License at that revision: MIT, Copyright (c) 2026 Anomaly.
- Frozen license text: `provenance/opencode-mobile-LICENSE.txt`.
- Import date: 2026-12-14.
- Approval: owner-directed managed native fork; preserve working behavior and build OpenRho's differentiated product on it.
- Baseline scope: the complete upstream tree, imported with Git history and without source paraphrasing or origin laundering.

## Rules for every change

1. Preserve the MIT notice and upstream copyright. A copied-and-modified source file gets an origin header naming the upstream repository, revision and license, and a record in `provenance/ledger.json` describing the change.
2. Do not paste upstream source into an AI prompt to have it paraphrased or disguised. Direct licensed modification is recorded as derivative work. A feature represented as clean-room must be implemented from a dated behavioral specification in a separate session that receives no upstream source.
3. Treat all artwork, icons, sounds, screenshots, animations, fonts and other assets as unlicensed until their exact license is proven. Record investigated-but-excluded assets in the ledger. Use original OpenRho/RHOBEAR assets.
4. No OpenCode/Anomaly brand, store copy, marketing images, icons or trade dress in the product. Functional compatibility is not permission to imitate product identity.
5. Use the RHOBEAR house look and Rho orb. Preserve useful interaction behavior while making visual composition, assets, copy, navigation details and product identity distinctly OpenRho.
6. Update `docs/DIFFERENTIATION.md` with every deliberate difference and keep same-size comparison evidence for changed screens.
7. Keep third-party dependencies pinned and recorded in `provenance/sbom.json`; preserve their notices.
8. Human IP counsel must review notices, provenance and side-by-side product screenshots before public release or a raise. This is a release gate, not a reason to delay internal engineering.
