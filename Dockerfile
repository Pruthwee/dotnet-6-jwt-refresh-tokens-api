# Build stage: .NET 6 SDK (WebApi.csproj targets net6.0)
FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# Copy the project file first so the restore layer is cached
COPY WebApi.csproj ./
RUN dotnet restore WebApi.csproj -r linux-x64

# Copy the source and publish self-contained: the runtime base image
# (mcr.microsoft.com/dotnet/runtime:6.0) has no ASP.NET Core shared framework
COPY . .
RUN dotnet publish WebApi.csproj -c Release -r linux-x64 --self-contained true -o /app/publish

# Runtime stage
FROM mcr.microsoft.com/dotnet/runtime:6.0 AS final
WORKDIR /app

COPY --from=build /app/publish .

# Kestrel listens on 8080 (non-root user cannot bind ports below 1024)
ENV ASPNETCORE_URLS=http://+:8080 \
    ASPNETCORE_ENVIRONMENT=Production \
    DOTNET_RUNNING_IN_CONTAINER=true \
    DOTNET_gcServer=0 \
    DOTNET_GCHeapHardLimitPercent=4B \
    DOTNET_EnableDiagnostics=0 \
    LANG=en_US.UTF-8 \
    TZ=UTC

EXPOSE 8080

# Run as a non-root user
USER 10001

# Exec form: the application is PID 1 and receives SIGTERM for a graceful shutdown
ENTRYPOINT ["./WebApi"]
