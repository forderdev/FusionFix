-- Runs a command line and returns what it printed.
--
-- The file system the game sees is shimloader's, which cannot rename or link
-- files. cmd.exe works on the real folders and finds their paths in its
-- environment, as %SHIMLOADER_PAK_DIR% and so on. Starting it takes a moment, so
-- it is only used when there is something to do.
--
-- The brackets matter: the game has no console, and cmd.exe gives up on the rest
-- of the line when an error message has nowhere to go.
return function(line)
    local pipe = io.popen("(" .. line .. ") 2>&1")
    if not pipe then return "" end
    local said = pipe:read("a")
    pipe:close()
    return said
end
