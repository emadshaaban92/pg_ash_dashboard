import Config

# Only this repository's own tests are configured. The library reads nothing
# from application config.
if config_env() == :test, do: import_config("test.exs")
