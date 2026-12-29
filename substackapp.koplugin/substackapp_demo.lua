-- The sample feed stays entirely local and exercises the normal EPUB path.
local topics = {
    {
        "Field Journal",
        "A walk before breakfast",
        "Where the canal meets the first train of the day.",
        "At six the bakery was quiet. One bulb lit the counter. Outside, a blackbird worked on the first three notes of a song.",
        "I followed the canal as far as the old station. From the bridge, the first train looked almost still. Its reflection ran ahead in the ripples.",
    },
    {
        "Paper Trails",
        "A map in the margin",
        "Following a pencil line through a secondhand book.",
        "The previous owner had drawn a tiny street map on page forty. The names were gone, but the angle of the river looked familiar.",
        "At the library I laid the book beside a city atlas. A single crooked lane survived. I decided to walk it before the light went.",
    },
    {
        "Small Hours",
        "The night bus at dawn",
        "A city changes shifts at the last stop.",
        "The last night bus and the first morning bus use the same platform. For three minutes their doors face each other.",
        "One driver brought tea. The other brought a newspaper folded to the crossword. At six they traded, shut the doors and pulled away.",
    },
    {
        "Workshop",
        "The quietest clock",
        "An afternoon with a watch repairer.",
        "I had expected a room full of ticking. Instead the repairer kept each movement in a shallow drawer lined with green felt.",
        "She opened one drawer and held the watch to my ear. A spring I could barely see was dividing the afternoon into equal pieces.",
    },
    {
        "Window Seat",
        "Weather over the ridge",
        "A notebook from the slow train north.",
        "We entered the tunnel in bright light. Two minutes later the windows were white with sleet.",
        "Across the aisle a child drew a sun on the glass. The little streams of water made the rays grow longer all the way to the coast.",
    },
}
local Demo = {}
function Demo.list()
    local posts = {}
    for i = 1, 100 do
        local t = topics[(i - 1) % #topics + 1]
        posts[i] = {
            slug = "demo-" .. i,
            publication_id = "local",
            title = t[2] .. "  ·  " .. i,
            publication = { name = t[1] },
            subtitle = t[3],
            demo = i,
        }
    end
    return { posts = posts }
end
function Demo.read(p, id)
    local t = topics[(p.demo - 1) % #topics + 1]
    return {
        id = id,
        title = p.title,
        publication = t[1],
        subdomain = "",
        metadata = { subtitle = t[3] },
        html_content = "<p>"
            .. t[4]
            .. "</p><p>"
            .. t[5]
            .. "</p><h2>Try the reader</h2>"
            .. "<p>Tap the bottom edge to adjust the type. Hold a word to open the dictionary. "
            .. "Use the file browser button at the top to return to the same row.</p>",
    }, {}
end
return Demo
