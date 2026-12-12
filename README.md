# InfraForge

**Your entire infrastructure. One app.**

A free, open-source, native SwiftUI app for iPhone and iPad to monitor, and later manage, a homelab. No subscriptions, paid features, server limits, mandatory cloud, ads or default telemetry.

**Status: Milestone 1 (connection proof of concept). There is no usable app yet.** The only app here is a disposable connection probe.

- [Product proposal](docs/PRODUCT_PROPOSAL.md)
- [Milestone 1 report](docs/MILESTONE_1_REPORT.md): what is tested and what is not
- [Device test steps](docs/DEVICE_TEST.md)
- [Security](SECURITY.md)

## Build and test

Requires Xcode 27, iOS 26+ devices, and XcodeGen. Docker for the Linux tests.

```sh
just test        # package tests on macOS
just test-linux  # restricted access and Docker, in a throwaway container
just ipa         # unsigned device IPA
```

## License

[MPL-2.0](LICENSE). The InfraForge name and any icon are not licensed for use by other products.
Third-party components: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
