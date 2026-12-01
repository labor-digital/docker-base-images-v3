#!/bin/bash
# npm always runs as the node user, also in project hooks (/opt/project/*.sh) and /opt/build.sh, as in v2.
# v2 did this with sudo; production images have no sudo, so runuser (the dev image overrides it with its sudo wrapper).
npm(){
  runuser -u node -- /usr/local/bin/npm "$@"
  if [ $? -ne 0 ]; then exit 1; fi
}
