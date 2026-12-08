# Build from the repository root:
#   docker build -f gateway/Dockerfile -t aura-gateway .
FROM dart:stable AS build
WORKDIR /src
COPY gateway ./gateway
# The repo workspace includes the Flutter app; build the gateway on its own.
RUN printf 'name: gateway_ws\npublish_to: none\nenvironment:\n  sdk: ^3.10.0\nworkspace:\n  - gateway\n' > pubspec.yaml \
 && dart pub get \
 && dart compile exe gateway/bin/server.dart -o /server

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /server /server
EXPOSE 8080
CMD ["/server"]
