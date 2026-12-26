#!/usr/bin/env bash
# Resolve the public Java SDK without the operator's Maven cache or settings.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
project=$(mktemp -d)
trap 'rm -rf "$project"' EXIT
cd "$project"
echo '<settings/>' > settings.xml
cat > pom.xml <<EOF
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>example</groupId><artifactId>consumer</artifactId><version>1</version>
  <repositories>
    <repository>
      <id>shortify</id><url>https://maven.shortify.com</url>
      <releases><checksumPolicy>fail</checksumPolicy></releases>
      <snapshots><enabled>false</enabled></snapshots>
    </repository>
  </repositories>
  <dependencies>
    <dependency>
      <groupId>com.shortify</groupId><artifactId>shortify-java</artifactId><version>$version</version>
    </dependency>
  </dependencies>
</project>
EOF
mvn -B -ntp -s settings.xml -gs settings.xml -Dmaven.repo.local="$project/repo" \
  org.apache.maven.plugins:maven-dependency-plugin:3.8.1:build-classpath -Dmdep.outputFile=classpath
# Maven's local repository tracking files vary between resolver versions.
# Compare the actual runtime dependency with the public release.
curl --fail --silent --show-error --retry 3 -o published.jar \
  "https://maven.shortify.com/com/shortify/shortify-java/$version/shortify-java-$version.jar"
cat > Consumer.java <<'EOF'
import com.shortify.sdk.Shortify;
import java.nio.file.Files;
import java.nio.file.Path;

class Consumer {
    public static void main(String[] args) throws Exception {
        var loaded = Path.of(Shortify.class.getProtectionDomain().getCodeSource().getLocation().toURI());
        if (Files.mismatch(loaded, Path.of("published.jar")) != -1) {
            throw new AssertionError("Loaded SDK differs from maven.shortify.com");
        }
        var client = new Shortify("sk_live_example");
        if (client.links == null) throw new AssertionError();
        System.out.println("Loaded the published Shortify Java client");
    }
}
EOF
java --class-path "$(cat classpath)" Consumer.java
