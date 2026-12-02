# Build stage
FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# Copy project file and restore dependencies
COPY *.csproj ./
RUN dotnet restore

# Copy source and publish
COPY . .
RUN dotnet publish -c Release -o /app/publish

# Runtime stage
FROM mcr.microsoft.com/dotnet/sdk:6.0
WORKDIR /app

# Create non-root user
RUN groupadd -r appuser && useradd -r -g appuser appuser

# Copy published output from build stage
COPY --from=build --chown=appuser:appuser /app/publish .

# Environment settings
ENV ASPNETCORE_URLS=http://+:8080
ENV ASPNETCORE_ENVIRONMENT=Production
ENV DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=false
ENV DOTNET_GC_SERVER=true
ENV DOTNET_GC_CONCURRENT=true
ENV DOTNET_gcConcurrent=1
ENV DOTNET_gcServer=1

# Non-root user
USER appuser

# Expose the application port
EXPOSE 8080

# Entry point
ENTRYPOINT ["dotnet", "WebApi.dll"]
