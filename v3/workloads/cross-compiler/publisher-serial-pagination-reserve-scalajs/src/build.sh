#!/bin/bash
set -euo pipefail

launcher=target/sbt-launch.jar
mkdir -p target
if [[ ! -f "$launcher" ]]; then
    curl -fsSL --retry 3 https://repo.maven.apache.org/maven2/org/scala-sbt/sbt-launch/1.11.7/sbt-launch-1.11.7.jar -o "$launcher"
fi
printf '%s  %s\n' f92a2095ac75008764fe3b2b793ffe624c4fbef5bfd9b0022e4bc2daf668c651 "$launcher" | shasum -a 256 -c -
export COURSIER_REPOSITORIES=https://repo.maven.apache.org/maven2
java -XX:ActiveProcessorCount=2 -Xmx768m -Dsbt.override.build.repos=true -Dsbt.repository.config="$PWD/repositories" \
     -Dsbt.supershell=false -Dsbt.log.noformat=true -jar "$launcher" fullLinkJS
cp target/scala-2.13/publisher-serial-pagination-reserve-scalajs-opt/main.wasm out.wasm
