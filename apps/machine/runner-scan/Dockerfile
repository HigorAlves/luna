# The scan image (RFC 0021): gitleaks, osv-scanner, trivy and semgrep, pinned, and the script that runs them on a change.
# Built by `apps/machine/runner/build.sh --scan` with apps/machine as the context (Dockerfile.dockerignore sends only what is copied here).
# The machine runs it with no network and no credential. The databases are not in the image: the machine mounts them at /db.
# It holds no Semgrep rule: their licence does not allow anyone to distribute them.
FROM node:24-slim

ARG GITLEAKS_VERSION=8.30.1
ARG GITLEAKS_SHA256_AMD64=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
ARG GITLEAKS_SHA256_ARM64=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080
ARG OSV_SCANNER_VERSION=2.8.1
ARG OSV_SCANNER_SHA256_AMD64=57f5f728d1d2e5fe74c38e9e900d3ce707316b206360cfc3a798eb997d183b1f
ARG OSV_SCANNER_SHA256_ARM64=883a9bd165b837e92a745ec87d7a307d663420009f553d1a78415a399a7d63fc
ARG TRIVY_VERSION=0.77.0
ARG TRIVY_SHA256_AMD64=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6
ARG TRIVY_SHA256_ARM64=fd74c0251b136a68532f1cdbe38c3a52c2da1b4f11b0b81f643babfbc36ca595

COPY runner/fetch-release.sh /tmp/fetch-release.sh
COPY runner-scan/requirements.lock /tmp/requirements.lock
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates curl python3 python3-venv \
 && case "$(dpkg --print-architecture)" in \
      amd64) gl=x64; osv=amd64; tr=64bit; glsum=$GITLEAKS_SHA256_AMD64; osvsum=$OSV_SCANNER_SHA256_AMD64; trsum=$TRIVY_SHA256_AMD64 ;; \
      arm64) gl=arm64; osv=arm64; tr=ARM64; glsum=$GITLEAKS_SHA256_ARM64; osvsum=$OSV_SCANNER_SHA256_ARM64; trsum=$TRIVY_SHA256_ARM64 ;; \
      *) echo "unsupported architecture" >&2; exit 1 ;; esac \
 && sh /tmp/fetch-release.sh gitleaks/gitleaks "v${GITLEAKS_VERSION}" "gitleaks_${GITLEAKS_VERSION}_linux_${gl}.tar.gz" /tmp/gitleaks.tar.gz \
 && sh /tmp/fetch-release.sh google/osv-scanner "v${OSV_SCANNER_VERSION}" "osv-scanner_linux_${osv}" /tmp/osv-scanner \
 && sh /tmp/fetch-release.sh aquasecurity/trivy "v${TRIVY_VERSION}" "trivy_${TRIVY_VERSION}_Linux-${tr}.tar.gz" /tmp/trivy.tar.gz \
 && printf '%s  %s\n' "$glsum" /tmp/gitleaks.tar.gz "$osvsum" /tmp/osv-scanner "$trsum" /tmp/trivy.tar.gz | sha256sum -c - \
 && tar -xzf /tmp/gitleaks.tar.gz -C /usr/local/bin gitleaks \
 && tar -xzf /tmp/trivy.tar.gz -C /usr/local/bin trivy \
 && install -m 0755 /tmp/osv-scanner /usr/local/bin/osv-scanner \
 && python3 -m venv /opt/semgrep \
 && /opt/semgrep/bin/pip install --no-cache-dir --disable-pip-version-check --require-hashes -r /tmp/requirements.lock \
 && ln -s /opt/semgrep/bin/semgrep /opt/semgrep/bin/pysemgrep /usr/local/bin/ \
 && apt-get purge -y curl python3-venv && apt-get autoremove -y \
 && rm -rf /tmp/* /var/lib/apt/lists/* \
 && gitleaks version && osv-scanner --version && trivy --version && semgrep --version

COPY runner-scan/scan.ts runner-scan/scan-lib.ts /opt/luna-scan/
LABEL dev.hardness.scan="1"
USER node
WORKDIR /tmp
ENTRYPOINT ["node", "/opt/luna-scan/scan.ts"]
