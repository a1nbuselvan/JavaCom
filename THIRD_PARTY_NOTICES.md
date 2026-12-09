# Third-Party Notices

JavaCom's prebuilt macOS application bundle (`JavaCom.app` / `JavaCom.dmg`) can bundle an unmodified runtime copy of **Eclipse Temurin JDK 21** (Eclipse Adoptium).

- **Eclipse Temurin / OpenJDK** is licensed under the **GNU General Public License, version 2, with the Classpath Exception (GPLv2+CE)**.
- Upstream source and build scripts are maintained by the Eclipse Adoptium project:
  - https://github.com/adoptium/jdk21u
  - https://github.com/adoptium/temurin-build
- Inside a packaged `JavaCom.app`, the bundled JDK resides at `Contents/Resources/jdk`, and its `legal/` directory contains the full OpenJDK module licenses and notices.
