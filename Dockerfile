# syntax=docker/dockerfile:1

# ---- Build stage: .NET 6 SDK (the project targets net6.0) ----
FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# Copy the project file first so the restore layer is cached
COPY WebApi.csproj ./
RUN dotnet restore WebApi.csproj -r linux-x64

# Copy the source and publish. The runtime image has no ASP.NET Core shared
# framework, so the application is published self-contained for linux-x64.
COPY . ./
RUN dotnet publish WebApi.csproj -c Release -r linux-x64 --self-contained true -o /app/publish

# ---- Runtime stage: the job's base image ----
FROM mcr.microsoft.com/dotnet/runtime:6.0 AS final
WORKDIR /app

# Non-root user
RUN groupadd --system --gid 10001 appgroup \
    && useradd --system --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin appuser

COPY --from=build --chown=10001:10001 /app/publish ./

ENV ASPNETCORE_ENVIRONMENT=Production \
    ASPNETCORE_URLS=http://+:8080 \
    DOTNET_RUNNING_IN_CONTAINER=true \
    DOTNET_gcServer=0 \
    DOTNET_GCHeapHardLimitPercent=4B \
    DOTNET_EnableDiagnostics=0 \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=UTC

EXPOSE 8080

USER 10001:10001

# Exec form: the application is PID 1 and receives SIGTERM for a graceful shutdown
ENTRYPOINT ["/app/WebApi"]
