# ci_tooling

Shared actions used by various akrherz repos and anybody else, if you like
brittle things that are horribly engineered by daryl.

## iemwebfarm action

1. Setups micromamba in a default manner
2. Runs iemwebfarm.sh to setup Apache, mod_wsgi, and other things.

Apache listens for HTTPS on `127.0.0.1:443` rather than all interfaces, avoiding
conflicts with the GitHub Actions outbound proxy on `127.0.0.2:443`. HTTP
listening is unchanged.

If Apache fails to restart, the action prints its service status, recent journal
entries, and listening sockets to help diagnose port conflicts and other errors.

An example repo can reuse this like so:

```yaml
- uses: akrherz/ci_tooling/actions/iemwebfarm@main
  with:
    environment-file: environment.yml
    python-version: ${{ matrix.PYTHON_VERSION }}
    environment-name: prod
```
