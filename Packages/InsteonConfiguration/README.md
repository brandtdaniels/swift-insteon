# InsteonConfiguration

What a front end that talks to a modem reads before it connects. The `insteon` command and the
server share it, so neither depends on the other's code.

- `EnvironmentFile`: finds the per-user environment file, checks its owner and permissions before
  reading it, and merges its variables into the environment
- `DotEnv`: reads a file of environment variables in `.env` form
- `EnvironmentKey`: the names of the environment variables for a Hub's host, port, user name and
  password
- `ModemTarget`: which modem to use, a Hub at a host or a modem on a serial port, from the options
  given or the environment, and the Hub's location, refused before connecting when it isn't a
  private IPv4 address the password may go to
- `HubCredentials`: a Hub's user name and password from the environment, never printed
- `CachePaths`, `CatalogCache`, `CatalogCopies` and `CachedCatalogFiles`: where the per-user cache
  directory is, and which copy of the Insteon device catalog to use, the one the package ships
  with or the newer one `insteon catalog update` saved there. The server reads that copy when it
  starts, and downloads into it only when its `--catalog-updates` setting is on
- `ConfigurationError`, `EnvironmentFileError` and `DotEnvError`: why a configuration can't be
  used, each with a one-line message

It holds no device logic and nothing a person sees beyond those messages. It depends only on
InsteonCore.
