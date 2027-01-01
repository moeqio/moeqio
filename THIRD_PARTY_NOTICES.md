# Third-party notices

This source package contains adapters for separately installed software. The Mojo SDK, compiler, standard library and runtime are not bundled. Install the toolchain separately as described in the README.

Dependencies vary by entry point:

- The Linux adapters use system headers and libraries, including the C and C++ runtimes and POSIX threads. The example runners use shell tools and native C helpers.
- Storage adapters use SQLite. Other native adapters use libcurl for HTTPS event streams, zlib for gzip and OpenSSL libcrypto for digests.
- Desktop adapters use GTK 3, WebKitGTK (WebKit2 4.1 API), GLib and JavaScriptCore.

These external components have their own terms. Consult the license and notices supplied with each installed version before redistributing dependencies or applications built with them.
