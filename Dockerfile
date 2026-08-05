FROM fedora:44

RUN --mount=type=cache,target=/var/cache/libdnf5 \
    dnf install --setopt=keepcache=1 --assumeyes \
        cpio ukify erofs-utils dosfstools mtools 'dnf5-command(manifest)' yq createrepo
