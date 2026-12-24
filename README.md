# rellit packages

Signed apt, dnf/zypper and Flatpak repository for [Strax](https://strax-edit.dev) and [Franko](https://franko-mail.org), served at **<https://packages.rellit.de>**. The site has the setup instructions.

This repo holds only the scripts, the workflow, the start page and the public key. Packages are never committed: every run takes the two newest releases of [rellit/strax](https://github.com/rellit/strax) and [rellit/franko](https://github.com/rellit/franko), checks them against their `SHA256SUMS`, rebuilds and signs the whole repository, installs it in containers and only then deploys it to GitHub Pages.

| File | Purpose |
| --- | --- |
| `.github/workflows/publish.yml` | build and sign → test in containers → deploy |
| `scripts/fetch-releases.sh` | download and verify the releases |
| `scripts/build-repo.sh` | build the signed repository and the start page |
| `scripts/test.sh`, `scripts/test-install.sh` | install, update, remove; a changed index or package must be rejected |
| `scripts/create-key.sh` | one-time creation of the signing key, on the maintainer's machine only |
| `site/` | start page, `rellit.sources`, `rellit.repo` |
| `EINRICHTUNG.md` | maintainer setup and operation (German) |

License of the scripts: MIT. Build tools (apt-utils, rpm, createrepo_c, GnuPG, Flatpak, OSTree) come from the runner and are not part of what is served.
