"""catalog-select: the Catalog page of Dev Studio in the terminal with three
outdated plugins: ticking two and updating them, clearing ticks, then updating
the rest from the first row, ticking everything new, and removing a ticked one."""

from pathlib import Path

FRONTS = ("tui",)
PACKAGES = ["dev-studio"]
LIBRARY = "dev-studio"
SETTINGS = {"catalog": {"url": str(Path(__file__).resolve().parents[2])}}
FILES = {}
for name in ("context", "goal", "usage"):
    FILES[f"../.bone/plugins/{name}/manifest.json"] = '{"name": "%s", "version": "0.0.1"}' % name
    FILES[f"../.bone/plugins/{name}/ui/init.lua"] = ""


def play(u):
    u.type("/catalog")
    u.wait("Update all")
    u.wait("3 packages")
    u.snap("three updates")
    u.keys("Down")
    u.wait("space select")
    u.keys("Space", "Down", "Space")
    u.wait("Update selected")
    u.wait("enter update 2")
    u.snap("two ticked")
    u.keys("n")
    u.wait_gone("Update selected")
    u.keys("Space", "Up", "Space", "Enter")
    u.wait("Update 2 packages?")
    u.snap("the question")
    u.keys("y")
    u.wait("updated 2 packages")
    u.wait("1 update")
    u.snap("two updated")
    u.keys("Home")
    u.wait("1 package")
    u.keys("Enter")
    u.wait("Update 1 package?")
    u.keys("y")
    u.wait_gone("Update all")
    u.wait("Everything is up to date")
    u.snap("nothing left to update")
    u.keys("a")
    u.wait("Install selected")
    u.snap("everything new ticked")
    u.keys("n")
    u.wait_gone("Install selected")
    u.keys("End", "Up", "Space")
    u.wait("enter reinstall 1")
    u.keys("x")
    u.wait("Remove Usage?")
    u.snap("the question before removing")
    u.keys("y")
    u.wait("Usage removed")
    u.snap("one removed")
