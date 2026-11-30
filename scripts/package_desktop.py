"""Build a self-contained SZUWeb desktop distribution with its CLI and notices."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tarfile
import tempfile
import xml.etree.ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
DESKTOP = ROOT / "desktop"


def notices(stage, dotnet):
    """Retain the copyright, license and bundled notices of restored packages."""
    assets = json.loads((DESKTOP / "App/obj/project.assets.json").read_text(encoding="utf-8-sig"))
    cache_roots = [Path(path) for path in assets["packageFolders"]]
    dependencies = json.loads((stage / "SZUWeb.deps.json").read_text(encoding="utf-8-sig"))["libraries"]
    mit_terms = (ROOT / "LICENSE").read_text(encoding="utf-8").split("Permission is hereby", 1)[1]
    entries = {}

    def add(name, content):
        entries.setdefault(content.strip(), []).append(name)

    add("Avalonia", (DESKTOP / "packaging/Avalonia-LICENSE.txt").read_text(encoding="utf-8"))
    sdk_info = subprocess.check_output([dotnet, "--list-sdks"], text=True).splitlines()[-1]
    runtime_root = Path(sdk_info.rsplit("[", 1)[1].rstrip("]")).parent
    for name in ("LICENSE.txt", "ThirdPartyNotices.txt"):
        add(".NET · " + name, (runtime_root / name).read_text(encoding="utf-8-sig"))
    for identifier, info in sorted(dependencies.items()):
        if info["type"] not in {"package", "runtimepack"}:
            continue
        rel = identifier.lower().removeprefix("runtimepack.")
        package = next((base / rel for base in cache_roots if (base / rel).is_dir()), None)
        if package is None:
            if info["type"] == "runtimepack":
                continue  # The SDK license and runtime notices are included above.
            raise FileNotFoundError(identifier)
        spec = ET.parse(next(package.glob("*.nuspec"))).find("{*}metadata")
        if spec.findtext("{*}license") == "MIT":
            owner = spec.findtext("{*}copyright") or spec.findtext("{*}authors")
            add(identifier, f"{owner}\n\nPermission is hereby{mit_terms}")
        for file in sorted(package.iterdir()):
            if file.is_file() and file.name.lower().startswith(("license", "licence", "third-party-notice", "thirdpartynotice", "copying")):
                add(identifier + " · " + file.name, file.read_text(encoding="utf-8-sig", errors="replace"))
    with (stage / "THIRD-PARTY-NOTICES.txt").open("w", encoding="utf-8") as target:
        for content, names in entries.items():
            target.write("\n".join(names) + "\n\n" + content + "\n\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runtime", choices=["win-x64", "linux-x64"])
    args = parser.parse_args()
    dotnet = os.environ.get("DOTNET", "dotnet")
    with (ROOT / "Resources/Info.plist").open("rb") as file:
        version = plistlib.load(file)["CFBundleShortVersionString"]
    assert ET.parse(DESKTOP / "Directory.Build.props").findtext(".//Version") == version
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    platform = "windows" if args.runtime == "win-x64" else "linux"
    base = f"SZUWeb-{version}-{platform}-x64"
    with tempfile.TemporaryDirectory(dir=dist) as temporary:
        stage = Path(temporary) / "SZUWeb"
        for project in ["App/SZUWeb.Desktop.csproj", "Cli/SZUWeb.Cli.csproj"]:
            subprocess.run([dotnet, "publish", str(DESKTOP / project), "-c", "Release", "-r", args.runtime,
                            "--self-contained", "true", "-o", str(stage)], check=True)
        shutil.copy2(ROOT / "LICENSE", stage)
        shutil.copy2(ROOT / "Resources/Icons/SZUWeb.png", stage)
        notices(stage, dotnet)
        if platform == "windows":
            archive = Path(temporary) / (base + ".zip")
            with ZipFile(archive, "w", ZIP_DEFLATED) as output:
                for file in sorted(stage.rglob("*")):
                    if file.is_file():
                        output.write(file, file.relative_to(stage.parent))
        else:
            shutil.copy2(DESKTOP / "packaging/install-menu.sh", stage)
            for name in ("SZUWeb", "szuweb-cli", "install-menu.sh"):
                (stage / name).chmod(0o755)
            archive = Path(temporary) / (base + ".tar.gz")
            with tarfile.open(archive, "w:gz") as output:
                output.add(stage, "SZUWeb")
        final = dist / archive.name
        archive.replace(final)
    with final.open("rb") as source:
        digest = hashlib.file_digest(source, "sha256").hexdigest()
    (dist / (final.name + ".sha256")).write_text(digest + "\n", encoding="ascii")
    print(final)


if __name__ == "__main__":
    main()
