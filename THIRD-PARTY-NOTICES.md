# M2 networking dependency notices

AMSMB2 is pinned to amosavian/AMSMB2 tag 4.0.3, commit `1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0`.
Its Swift source headers identify the wrapper as MIT-licensed (Copyright © 2018 Mousavian).
The upstream README explains that the combined library statically contains LGPL-2.1 libsmb2 and distributes its combined product under LGPL-2.1; this app links the combined AMSMB2 product dynamically.

libsmb2 is pinned to commit `aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03` from sahlberg/libsmb2. Its `lib` and `include` library directories are LGPL-2.1-or-later; example programs use a separate BSD license and are not part of the app target.

The unmodified upstream combined LGPL license and libsmb2 COPYING notices are included as app resources in `Resources/ThirdParty`. Corresponding source is available at the pinned upstream commits:

- `https://github.com/amosavian/AMSMB2/tree/1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0`
- `https://github.com/sahlberg/libsmb2/tree/aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03`

swift-atomics 1.2.0 is resolved as the upstream package's test-only dependency; it is not referenced by the app's AMSMB2 library target. All revisions remain locked in Config/Package.resolved. No upstream source was modified.

Release packaging records source revisions and the actual embedded dynamic-framework SHA-256 in embedded-frameworks.json. The existing application license and other notices remain in LICENSE and NOTICE.
