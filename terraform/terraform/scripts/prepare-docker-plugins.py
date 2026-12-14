import hashlib
import json
import shutil
import tempfile
from pathlib import Path
from urllib.request import urlopen


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    plugins = json.loads((root / "dev/docker-plugins.json").read_text(encoding="utf-8"))
    assets = root / "env/.docker-plugins"
    assets.mkdir(exist_ok=True)

    with tempfile.TemporaryDirectory(dir=assets) as directory:
        for name, plugin in plugins.items():
            destination = assets / name
            checksum = plugin["sha256"]
            if destination.is_file() and hashlib.sha256(destination.read_bytes()).hexdigest() == checksum:
                continue

            print(f"Downloading {name}", flush=True)
            download = Path(directory) / name
            with urlopen(plugin["url"], timeout=60) as response, download.open("wb") as output:
                shutil.copyfileobj(response, output)

            if hashlib.sha256(download.read_bytes()).hexdigest() != checksum:
                raise SystemExit(f"SHA-256 checksum mismatch for {name}.")
            download.replace(destination)

    print(f"Verified Docker CLI plugins in {assets.relative_to(root)}")


if __name__ == "__main__":
    main()
