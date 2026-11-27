# Reproducible Android NDK + Gradle build environment for ~/ci.
# Produces signed or debug APKs/AABs from pure-C site sources + Android scaffold.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    ANDROID_NDK_VERSION=27.2.12479018 \
    GRADLE_VERSION=8.10.2 \
    CMAKE_VERSION=3.22.1

ENV ANDROID_NDK_HOME=${ANDROID_HOME}/ndk/${ANDROID_NDK_VERSION} \
    PATH=${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:/opt/gradle/gradle-${GRADLE_VERSION}/bin:${PATH}

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake curl git ninja-build \
        openjdk-17-jdk-headless perl pkg-config python3-pil unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Install Android command-line tools + SDK 35 + build-tools 35 + NDK r27 + CMake
RUN mkdir -p ${ANDROID_HOME}/cmdline-tools \
    && curl -fLsS https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip -o /tmp/cmdline.zip \
    && unzip -q /tmp/cmdline.zip -d ${ANDROID_HOME}/cmdline-tools \
    && mv ${ANDROID_HOME}/cmdline-tools/cmdline-tools ${ANDROID_HOME}/cmdline-tools/latest \
    && rm -f /tmp/cmdline.zip \
    && yes | sdkmanager --licenses >/dev/null 2>&1 || true \
    && sdkmanager \
        "platform-tools" \
        "platforms;android-35" \
        "build-tools;35.0.0" \
        "ndk;${ANDROID_NDK_VERSION}" \
        "cmake;${CMAKE_VERSION}"

# Install pinned Gradle
RUN mkdir -p /opt/gradle \
    && curl -fLsS https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip -o /tmp/gradle.zip \
    && unzip -q /tmp/gradle.zip -d /opt/gradle \
    && rm -f /tmp/gradle.zip

WORKDIR /work/ci
