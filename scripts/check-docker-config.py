"""Only reviewed, non-secret settings may appear in the Stow template."""
import json
import sys

DEFAULTS = {'currentContext': 'podman',
 'plugins': {'-x-cli-hints': {'enabled': 'true'},
             'ai': {'hooks': 'build,buildx build,run,compose'},
             'compose': {'hooks': 'logs,compose logs,compose attach,compose '
                                  'up'},
             'debug': {'hooks': 'exec'}},
 'features': {'hooks': 'true'}}


def valid(data):
    try:
        # Reject extra fields and duplicate keys even if a later value hides them.
        return json.loads(data, object_pairs_hook=lambda pairs: dict(pairs) if len(dict(pairs)) == len(pairs) else None) == DEFAULTS
    except (ValueError, UnicodeError):
        return False


if __name__ == "__main__":
    sys.exit(0 if valid(sys.stdin.buffer.read()) else 1)
