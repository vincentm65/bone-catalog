"""theme-dev-studio: a chat turn in the Dev Studio library, its command menu
(/menu) as it opens and searched for that chat, its model picker (/model) and
its settings (/config), in both apps; the desktop app also switches to light
and back."""

PACKAGES = ["dev-studio"]
LIBRARY = "dev-studio"
MODEL = 'return { content = "studio reply" }'


def play(u):
    u.type("first question")
    u.wait("studio reply")
    u.snap("the first turn")
    u.type("/menu")
    u.wait("Search commands, settings and chats")
    u.wait("Change model")
    u.snap("the command menu")
    u.type("first q", enter=False)
    u.wait("Chats")
    u.wait_gone("Change model")
    u.snap("the chat found in the command menu")
    u.keys("Escape")
    u.wait_gone("Chats")
    u.type("/model")
    u.wait("Manage models")
    u.snap("the model picker")
    u.keys("Escape")
    u.wait_gone("Manage models")
    u.type("/config")
    u.wait("Models and providers")
    u.snap("the settings")
    if u.front == "gui":
        u.click("Light")
        u.snap("the settings in light")
        u.click("Dark")
        u.snap("the settings in dark")
    u.keys("Escape")
    u.wait_gone("Models and providers")
