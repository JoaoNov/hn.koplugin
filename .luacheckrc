std = "luajit"
unused_args = false
self = false -- implicit self is fine
read_globals = { "G_reader_settings" }
exclude_files = { "hackernews/entities.lua" } -- generated data
files["spec"] = {
    std = "+busted",
    max_line_length = false, -- expected markup reads best unbroken
}
