/// The `insteon` command's help: an overview, and a page for each subcommand.
public enum HelpText {

  /// The help for a subcommand, or the overview.
  ///
  /// - Parameter topic: A subcommand's name, or `nil` for the overview.
  /// - Returns: The help, or `nil` if `topic` isn't a subcommand.
  public static func text(for topic: String?) -> String? {

    guard let topic else {

      return overview

    }

    return switch topic {
    case "discover": discover
    case "hubs": hubs
    case "info": info
    case "links": links
    case "link": link
    case "unlink": unlink
    case "remove": remove
    case "observe": observe
    case "backup": backup
    case "transfer": transfer
    case "device": device
    case "scene", "group": scene
    case "beep": beep
    case "modem": modem
    case "watch": watch
    case "catalog": catalog
    default: nil
    }

  }

  /// The overview: the command's usage, options, subcommands and environment.
  public static let overview = """
    Drive an Insteon Hub or modem, and its devices, from the terminal.

    Usage: insteon [--hub HOST[:PORT] | --hub NAME | --serial PATH] [--env-file PATH] [--json] COMMAND [OPTIONS]

    Commands:
      discover            Find Hubs on the local network
      hubs                List the Hub files, with each Hub's address
      info                Show the modem's Insteon ID, identity and product; for a Hub Pro,
                          its versions and devices
      links               List the modem's ALL-Link database
      link [ADDRESS]      Link a device to the modem, by its address or its SET button
      unlink [ADDRESS]    Unlink a device from the modem, with its SET button or, with
                          --all, by its address
      remove ADDRESS      Remove a device from the network: unlink it from the modem,
                          forget it and show its factory reset steps
      observe [ADDRESS]   Record what a device did, or with no ADDRESS what a Hub Pro
                          reports, as a JSON file to share, using only reads
      backup FILE         Read the modem's network, or a Hub Pro's device list, into a
                          backup file, using only reads; --check FILE checks a file
      transfer plan FILE  Plan how a backup's devices move to the connected modem, and
                          write nothing
      transfer apply FILE Carry out that plan on the connected modem, reading before every
                          write
      transfer verify     Ask each device of a backup to answer through the connected
                          modem
      device ADDRESS ...  Control a device, read and change its settings, or read its
                          ALL-Link database
      scene GROUP on|off  Turn the devices in one of the modem's groups on or off
      beep [--double]     Make the modem beep
      modem send HEX      Send the modem a serial command as given, for exploring
      watch               Print what the modem hears until Control-C
      catalog [update]    Show the Insteon device catalog's version, or download the latest
                          compatible one

    Options:
      --hub HOST[:PORT]   The Hub to use, by its private IPv4 address, such as 192.168.1.20.
                          Defaults to INSTEON_HUB_HOST and INSTEON_HUB_PORT. A host that
                          answers as a Hub Pro is read and controlled over its local HTTP
                          interface, without a user name or password, one request at a
                          time: info, observe and device ADDRESS id, status, on, off,
                          ping and beep. Any other command says a Hub Pro can't do it.
      --hub NAME          The Hub whose file is hubs/NAME.env next to the environment file.
                          A name uses a-z, 0-9, hyphen and underscore, 1 to 32 characters.
                          A file may hold only the address: a Hub Pro needs no credentials.
      --serial PATH       A modem on a serial or USB port, such as /dev/ttyUSB0 (macOS and Linux).
      --env-file PATH     Read environment variables from PATH instead of the default file.
      --json              Print JSON, where the command supports it.
      -h, --help          Show help. 'insteon COMMAND --help' shows a command's help.

    Environment:
      INSTEON_HUB_USERNAME, INSTEON_HUB_PASSWORD
                          The user name and password printed on the Hub. They're read only
                          from the environment or the environment file, never from the
                          command line.
      INSTEON_HUB_HOST, INSTEON_HUB_PORT
                          The Hub to use when --hub isn't given, by its private IPv4
                          address.

    The Hub's address:
      The Hub's user name and password go only to an IPv4 address in 10.0.0.0/8,
      172.16.0.0/12 or 192.168.0.0/16, where a Hub on a home network is. A host name, an IPv6,
      loopback or link-local address, and a public address are refused before anything is
      sent; through a VPN, give the Hub's address on the home network. Requests go to the Hub
      directly, never through a proxy. On Linux, where http_proxy, HTTP_PROXY, all_proxy or
      ALL_PROXY sets one, add the Hub's exact address to no_proxy, such as
      no_proxy=192.168.1.20; an address range there isn't read.

    Environment file:
      $XDG_CONFIG_HOME/insteon/env, or ~/.config/insteon/env, or the file --env-file names,
      holds KEY=VALUE lines, such as INSTEON_HUB_PASSWORD=..., for the variables above. A
      variable set in the environment wins over the file. The file must belong to you and be
      writable only by you; make it readable only by you with 'chmod 600'. It's never read
      from the current directory.

    Files:
      $XDG_CACHE_HOME/insteon/identities.json, or ~/.cache/insteon/identities.json, keeps the
      identities devices reported to 'link', 'links --identify' and 'device ADDRESS id', so
      later commands can name them. 'links', 'device ADDRESS links' and 'device ADDRESS id'
      also keep in it the modem's and devices' ALL-Link databases, each device's engine, last
      level and the time it last answered, and the Hub's address, port and Insteon ID. It
      never holds the Hub's user name or password.
      $XDG_CACHE_HOME/insteon/catalog.json, or ~/.cache/insteon/catalog.json, with
      catalog-version.json beside it, is the Insteon device catalog 'catalog update'
      downloaded. It holds only the public catalog.

    Example:
      insteon --hub 192.168.1.20 info
    """

  /// The help for `insteon discover`.
  public static let discover = """
    Usage: insteon discover [--local] [--insteon-connect | --insteon-stage] [--all]
                            [--identify [HOST[:PORT]]] [--json]

    Finds Hubs and Hub Pros. Only the local network is searched unless --insteon-connect or
    --insteon-stage is given; give --local as well for both ways. A run asks one of Insteon's
    services at most, so --insteon-connect and --insteon-stage can't be given together.
      --local             Look on the local private subnets, without credentials, stopping at
                          the first Hub. On macOS it first browses Bonjour for a Hub Pro. It
                          then asks each address for a Hub's page and, for a Hub Pro's
                          interface, a read of its root and its settings. Results are
                          candidates: check the address before sending a password there.
                          The default. A Hub Pro is listed with its address; use --hub with
                          it to read and control its devices.
      --all               Ask every address on the local network, rather than stopping at
                          the first Hub.
      --insteon-connect   Ask Insteon Connect, which lists the Hubs that reported from this
                          network in the past 24 hours, with their Insteon IDs and models.
                          This sends the network's public IP address to Insteon Connect.
      --insteon-stage     Ask Insteon's staging service, which lists the Hubs that reported to
                          it from this network, such as a Hub Pro that announces only there,
                          with their Insteon IDs, models and firmware. This sends the
                          network's public IP address to Insteon's staging service.
      --identify          Ask Hubs found at a private address for Get IM Info, with the
                          configured INSTEON_HUB_USERNAME and INSTEON_HUB_PASSWORD, to show
                          their Insteon IDs and models. This sends the password, unencrypted,
                          so the command asks before sending it to each Hub found on port
                          25105, and stops at the first Hub that rejects it. A Hub Pro is
                          never sent a password. Without a terminal to ask at, name the one
                          Hub instead.
      --identify HOST[:PORT]
                          Ask only the Hub found at HOST, on PORT or port 25105, without
                          asking first.

    For each Hub it lists, it also shows the name of the file to save the Hub's settings in,
    in the hubs directory beside the environment file, and the command that then uses the
    Hub by name, such as 'insteon --hub hub-2b3c info'. The name is the Hub's type and the
    end of its Insteon ID or address.
    """

  /// The help for `insteon info`.
  public static let info = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] info [--json]

    Asks the modem about itself with Get IM Info: its Insteon ID, category, subcategory and
    firmware version, and the product the Insteon device catalog has for them.
    """

  /// The help for `insteon links`.
  public static let links = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] links [--identify] [--json]

    Reads the modem's whole ALL-Link database and lists each record: whether the modem
    controls the device or responds to it, the group, the device's address, the three data
    bytes, and the product the Insteon device catalog has for the device when its identity
    is known. Identities come from 'link' and 'device ADDRESS id', never from the records'
    data bytes.

      --identify          Ask each linked device for its identity with ID Request, one
                          request per device.
    """

  /// The help for `insteon link`.
  public static let link = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] link [ADDRESS] [--group N]
                   [--controller | --responder | --either] [--two-way | --one-way]
                   [--relay-state on|off [--dry-run] [--yes]]
                   [--timeout SECONDS] [--json]
           insteon [--hub HOST[:PORT] | --serial PATH] link ADDRESS --database
                   [--relay-state on|off] [--dry-run] [--yes] [--json]
           insteon [--hub HOST[:PORT] | --serial PATH] link --cancel

    With ADDRESS, the device's Insteon address from its label, links the device without its
    SET button: the modem starts ALL-Linking and sends the device Enter Linking Mode. A device
    the command hasn't identified is asked for its identity with ID Request first, so the
    Insteon device catalog can say how to link it; one that doesn't answer, as an i2CS device
    may not until it's linked, is linked as a device the catalog doesn't describe. When the
    catalog gives the device's links to a Hub, and no --group, --responder, --either,
    --two-way or --one-way is given, the command makes those links in the catalog's order,
    one at a time: the modem starts ALL-Linking in each link's role and group, and the device
    joins with Enter Linking Mode, or with its SET button where the catalog says so. When
    the modem is the controller and the Insteon device catalog says the device is a light or
    switched load, it's first turned fully on with Light On, so it links with full on as its
    on-level; any other device, such as an I/O module or a lock, links with whatever on-level
    it captures. If the device doesn't answer, as an i2CS device may not until it's linked,
    the command falls back to its SET button.

    Without ADDRESS, puts the modem into linking mode with Start ALL-Linking, then waits for
    someone to press and hold a device's SET button, and prints the linked device.

    When the modem reports a link other than the one asked for, such as one in another group
    or with another device, the command fails, and keeps the identity the modem reported for
    the device, so 'insteon links' names its product. When the modem controls the link it
    reported, the message gives the group the link is in and the 'insteon unlink' command
    that removes it.

    Either way, when the modem is the controller and the catalog says the device can
    control, the device is then linked back without a second SET press, with the modem as
    its responder, so the modem hears the device's buttons. It's linked back in the first
    group the catalog says it controls, group 1 when it controls that. A device that doesn't
    link back that way is linked with its SET button: the command says how to put it into
    linking mode and waits for Return before the modem joins it. With --relay-state, no SET
    button is asked for.

      --group N           The modem's ALL-Link group, from 0 to 254. Defaults to 0, as
                          Insteon's Hub app links devices.
      --controller        The modem controls the device. The default.
      --responder         The modem responds to the device, which is the controller, so it
                          goes into linking mode first: the command says how, and waits for
                          Return before starting the modem. With ADDRESS, the modem joins the
                          device's group a link back uses, not the --group one.
      --either            The modem controls the device or responds to it, as the device asks.
      --two-way           Link the device back even when the catalog doesn't say it can
                          control, or doesn't have it.
      --one-way           Don't link the device back: the modem only controls it.
      --timeout SECONDS   How long to wait for the SET button. Defaults to 240, the time the
                          modem stays in linking mode.
      --relay-state on|off
                          With ADDRESS, the state a relay records, so a group On from the
                          modem sets the relay to it and a group Off sets the opposite. See
                          below. Not with --responder, --either or --cancel.
      --cancel            Take the modem out of linking mode with Cancel ALL-Linking.

    With ADDRESS and --relay-state, the device's main group must be a relay whose type the
    catalog says how it holds a state, and the device must already be linked to the modem, or
    nothing is changed. The command reads the flags the catalog names for that and the
    relay's status, shows what it will switch and put back, and asks before it switches
    anything; --yes skips the question, which is needed without a terminal, and --dry-run
    shows the plan and sends nothing more. When the relay isn't in the state, it
    switches the relay, and whatever it controls, such as a garage door opener, a lock or
    a valve, then reads its status again; a relay already in the state is sent nothing.
    When the flags of one of the catalog's sets that make every On and Off pulse the relay
    are all on, the state is ignored, the relay isn't switched and no flag is written. A
    relay with a flag on that keeps it from holding a state would return to its rest state
    before it links, so to record the other state, that flag is turned off first, when the
    catalog lets linking change it and the flag can be turned back on. The relay is read
    again as it links, and nothing is switched when it doesn't match the plan shown. The
    device is linked in one link, in the --group group, not by the catalog's links to a
    Hub, and never with its SET button. Then a relay whose flag was turned off is returned
    to its rest state and its flag turned back on, even when linking fails or Control-C
    stops it. A relay that holds a state keeps the state it recorded, and is switched back
    when linking fails or is stopped. Last, its responder record is read back to check the
    state it holds. Without --relay-state, a relay is never switched and its flags are
    never written.

    With ADDRESS and --database, links the device by writing the records of the catalog's
    links to a Hub straight into its ALL-Link database and the modem's, without linking
    mode or the SET button. Both databases are read first, and the command shows each
    write it plans and asks before making them. Records already there stay as they are; a
    device's new records go into its free slots, then past its last record, which moves
    the end of its database down first. A responder record holds the catalog's data bytes
    for the group, with full on as its on-level and 0.5 s as its ramp rate where the
    catalog gives no value. Each write is read back, and written once more if it reads
    back differently. The device must run i2CS and accept the modem, as it does once it
    holds a responder record of the modem, or run i2 by the catalog; the command writes
    nothing to a device whose database fails a checksum, has no end, has no room, or that
    the catalog doesn't give links for. A later 'unlink ADDRESS --database' removes every
    link between the device and the modem, not only the records this wrote.

      --database          Link by writing the ALL-Link databases, as above. Not with --group,
                          --controller, --responder, --either, --two-way, --one-way,
                          --timeout or --cancel. With --relay-state, Data 1 of the device's
                          responder record holds the state, 0xFF for on and 0x00 for off,
                          and the relay isn't switched; a responder record already there with
                          the other state is refused.
      --dry-run           With --database, show the writes and make none. With
                          --relay-state, show the plan and switch and link nothing.
      --yes, -y           With --database, write without asking; with --relay-state, switch
                          the relay without asking. Needed when standard input isn't a
                          terminal.

    With --json, prints one object, the same for every device: "links", every link the modem
    reported, in order, and "legs", each of the catalog's links to a Hub with its modemRole,
    modemGroup, deviceGroup, status (linked, failed or notRun), joinedBy and error, or an
    empty array when the device wasn't linked by them. With --relay-state, the object also
    has "relayState": the state, groupOn and groupOff (absent when the state is ignored),
    holdsState, releasingFlags, ignoresState, recordedData1, recordFailure, restored and
    restoreFailure; with --dry-run, it prints instead
    the plan as an object. With --database, prints the object 'insteon unlink --help'
    describes for --database.

    Control-C stops waiting and takes the modem out of linking mode.
    """

  /// The help for `insteon unlink`.
  public static let unlink = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] unlink [ADDRESS] [--group N]
                   [--controller | --responder] [--timeout SECONDS] [--json]
           insteon [--hub HOST[:PORT] | --serial PATH] unlink ADDRESS --all
                   [--timeout SECONDS] [--json]
           insteon [--hub HOST[:PORT] | --serial PATH] unlink ADDRESS --database
                   [--orphans] [--cascade] [--dry-run] [--yes] [--json]

    Removes a link with a device's SET button and prints the unlinked device. With ADDRESS,
    only that device's unlink is accepted, and its own steps are shown when its identity is
    known. Afterward, it says which groups still link the device.

    With ADDRESS and --all, removes every link between the modem and the device, in every
    group the modem's ALL-Link database has for it and in both directions, without its SET
    button: for a link the device controls, the device is sent Enter Unlinking Mode and the
    modem joins as responder; for a link in one of the modem's groups, the modem starts
    ALL-Linking in unlinking mode and the device is sent Enter Linking Mode. If that fails,
    the command says which links are left and how to remove them with the SET button.

      --group N           The modem's ALL-Link group in the link, from 0 to 254. With
                          ADDRESS, defaults to the group the modem's records for the device
                          show; links made before group 0 became the default are in group
                          1. Otherwise defaults to 0.
      --controller        The modem controls the device: the modem enters unlinking mode,
                          then the device's SET button is pressed. The default.
      --responder         The modem responds to the device, which is the controller, so it
                          goes into unlinking mode first: the command says how, and waits
                          for Return before the modem joins.
      --all               Remove every link with ADDRESS without its SET button, as above.
                          Not with --group, --controller or --responder.
      --timeout SECONDS   How long to wait. Defaults to 240, or with --all, 30 for each
                          link.

    With ADDRESS and --database, removes every link between the modem and the device by
    clearing the device's records of the modem in its ALL-Link database and deleting the
    modem's records of the device, without unlinking mode or the SET button. Both
    databases are read first, and the command shows each write it plans and asks before
    making them. No other record is changed, and no database is compacted. The modem's
    records go first, then the device's controller records and last its responder records;
    an i2CS device rejects the modem once its last responder record of the modem is gone,
    so that write isn't read back, and it can only be linked again with linking mode or
    its SET button. Every link with the modem goes, including the device's place in the
    modem's scenes. The plan also lists the device's records that name a device the modem
    has no record of; such a record can be a working link with another device never linked
    to the modem, such as a 3-way switch or a keypad button.

      --database          Unlink by writing the ALL-Link databases, as above. Not with
                          --group, --controller, --responder or --timeout.
      --orphans           With --database, also clear the device's records that name a
                          device the modem has no record of, first. This breaks any working
                          link they hold with a device never linked to the modem.
      --cascade           With --database, take the device out of the modem's scenes it is
                          in. Without it, a device in a scene is left as it is.
      --dry-run           With --database, show the writes and make none.
      --yes, -y           With --database, write without asking. Needed when standard input
                          isn't a terminal.

    With --database and --json, prints one object: "direction", "device", "modem", "engine",
    "product", "dryRun", "steps" (each write's kind, record and outcome), "inPlace",
    "orphans", and, once the writes are made, "mismatches", "deviceCheck" and "complete".
    """

  /// The help for `insteon remove`.
  public static let remove = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] remove ADDRESS [--scan]
                   [--force-modem-side] [--yes] [--timeout SECONDS] [--json]

    Removes a device from the network. First it removes every link between the modem and the
    device without its SET button, as 'unlink ADDRESS --all' does: the links the device
    controls first, and the modem's group 0 last. Once the modem's ALL-Link database, read
    again, has no links with the device, the identity cache forgets it: its identity, its
    state and the modem's records for it. Last, it shows the Insteon device catalog's steps
    to restore the device's factory settings, which erases the links the device itself
    keeps; the command never resets a device.

    If a link can't be removed that way, or the modem still has links with the device, the
    command says which and how to remove them, keeps the device, and fails.

    It asks before it starts. Without a terminal to ask at, it needs --yes.

      --scan              Also read the ALL-Link databases of the other devices the identity
                          cache knows, and list each record that still names the device, such
                          as a scene's. Those records are only listed, never changed.
      --force-modem-side  For a device that's gone, such as one thrown away or one whose
                          batteries are dead: when its links can't be removed through it,
                          or the modem still has links with it, delete the modem's records
                          for it directly with Manage ALL-Link Record, list them, and remove
                          it once none are left. The device's own records stay, so only use
                          it for a device that won't come back.
      -y, --yes           Don't ask first.
      --timeout SECONDS   How long to wait for each link to be removed. Defaults to 30.

    'unlink ADDRESS --all' removes the links and keeps the device in the identity cache.
    """

  /// The help for `insteon observe`.
  public static let observe = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] observe [ADDRESS] [--note TEXT]
                   [--output PATH] [--json]

    For a Hub Pro, leave out ADDRESS: it records the Hub Pro's software versions, the kinds of
    device it lists and, for each device, its category, subcategory, firmware version, SKU
    and the names of the commands it lists, with the product the catalog names. It sends only
    reads, one at a time, never a command. The file has the format
    insteon-hubpro-observation/1, described by
    Packages/InsteonCLI/Schemas/insteon-hubpro-observation-1.schema.json, and holds no
    address, name or place; share it so the catalog can learn which firmware versions behave
    alike.

    Records what a device did, as a small JSON file you can attach to an issue or a pull
    request, so others can help check the Insteon device catalog. The device must be linked
    to the modem.

    It asks the device Get Insteon Engine Version, ID Request, Product Data Request, the
    catalog's status request and the requests for its operating flags, and records for each
    whether the device answered, was silent or refused. A device that is asleep, such as a
    battery sensor, is silent; the file says it may need to be awake and states nothing
    about the device. Press its button first to wake it.

    The file's productKey is the key the device reported; "none" only when it answered
    Product Data Request and reported no key; and left out when the request got no answer,
    was refused or wasn't made.

    The file has the format insteon-observation/1, described by
    Packages/InsteonCLI/Schemas/insteon-observation-1.schema.json.

    It only reads. It never writes to a device, its ALL-Link database or its settings. The
    file never holds an address of a device, the modem or a Hub, a host, or account data.

      --note TEXT         Text to record with the observation, such as what the device is
                          and how it is set up. It is refused if it looks like an address.
      --output PATH       Write the JSON to PATH instead of standard output. An existing file
                          is never overwritten.
      --json              Accepted for consistency; the output is always JSON.

    The JSON goes to standard output, or to the file; a summary of the checks goes to
    standard error.
    """

  /// The help for `insteon backup`.
  public static let backup = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] backup FILE [--force] [--json]
           insteon backup --check FILE [--json]

    Reads the modem's identity and ALL-Link database, then each device the modem or the
    identity cache knows: its ID Request, its Light Status Request and its ALL-Link database.
    Every request is a read; nothing is written to the modem or a device. The file is plain
    JSON, readable only by you, and holds no Hub user name or password, token or address.
    Progress goes to standard error.

    A device that doesn't answer, rejects the modem or returns damaged records is in the file
    with the reason, and the command lists it and exits with status 2. Control-C stops the
    command and writes nothing.

    For a Hub Pro, it records the device list from its read endpoints: each device's address,
    name, type and identity. A Hub Pro gives out no ALL-Link databases, so each device is
    marked with that reason.

      --force             Replace FILE when it exists. Without it, an existing file is never
                          overwritten, and nothing is read.
      --check FILE        Check a backup without a modem: that it parses, its format and
                          checksum, what it counts, and the devices that have no database.
                          Exits with status 0 when the file is whole, 2 when devices have no
                          database, and 1 when the checksum fails or the file isn't a backup.
      --json              Print the summary as JSON.
    """

  /// The help for `insteon transfer`.
  public static let transfer = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] transfer plan FILE [--merge | --replace-database] [--json]
           insteon [--hub HOST[:PORT] | --serial PATH] transfer apply FILE [--merge | --replace-database] [--keep-going] [--dry-run] [--yes] [--force]
           insteon [--hub HOST[:PORT] | --serial PATH] transfer verify FILE

    Plans how the devices in a backup move to the connected modem, which has another address.
    Every device holds records that name the old modem as a controller, so each record is
    rewritten to name the new modem, with the same group and data bytes, and the old modem's
    matching records are added to the new one. The plan prints every step, grouped per device,
    each marked readOnly, configuration, link or destructive, with the exact record it would
    write. It writes nothing, and every request it sends is a read.

    A device is rewritten from afar only when it runs i2, or runs i2CS and is already
    controlled by the new modem, and the backup holds its whole database. The others, such as a
    device that runs i1, or i2CS without that link, or that didn't answer, are listed with
    the links to restore and the steps by hand, in the order to do them. Links between two
    devices are left as they are.

    When the connected modem already holds links, the plan refuses unless you choose how:

      --merge             Keep the modem's links and add the backup's.
      --replace-database  Remove the modem's links first, as destructive steps, then add
                          the backup's.
      --json              Print the plan as JSON. The same backup and modem make the same
                          bytes.

    A Hub Pro can be the connected modem: its address comes from its device list, and its
    ALL-Link database isn't read, so the plan says it assumes none.

    transfer apply FILE makes the same plan, shows it, and carries it out on the connected
    modem: it adds the old modem's records to it, then rewrites each device's records and reads
    each back. Every step reads before it writes, so running it again after an interruption
    writes only what is left. A record that reads as neither the backup's nor the plan's is
    left alone, and a write that wasn't confirmed is never sent again. It asks once for each
    kind of step, link and destructive, unless --yes is given.

      --keep-going  Go on to the next device after one fails, rather than stopping.
      --dry-run     Show the plan and write nothing.
      --yes, -y     Ask nothing.
      --force       Needed with --replace-database, which removes the modem's own links.

    A Hub Pro can't be the modem a transfer is applied to.

    transfer verify FILE asks each device of the backup, one at a time, to answer through the
    connected modem, and says which did. Each is sent a ping, which changes nothing, so it is
    safe on a Hub Pro too. It exits with status 2 when a device doesn't answer.
    """

  /// The help for `insteon device`.
  public static let device = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] device ADDRESS ACTION [--json]

    ADDRESS is the device's Insteon address, such as 1A.2B.3C, printed on it.

    On a Hub Pro, id, status, on, off, ping and beep run, each only when the Hub Pro lists the
    command for the device, and on and off take --fast when it lists FastOn and FastOff. The
    other actions say a Hub Pro can't do them. A command the Hub Pro doesn't confirm may have
    reached the device, and is never sent again.

    Actions:
      id                  Ask for the device's engine (Get Insteon Engine Version), its
                          category and subcategory (ID Request) and its product data (Product
                          Data Request), and show the product the Insteon device catalog has.
      ping                Check that the device answers (Ping).
      on [LEVEL] [--fast] Turn the device on (Light On), fully or to LEVEL percent, such as 50%.
                          A device the Insteon device catalog says is on/off only turns on.
                          --fast ignores the ramp rate (Light On Fast), and needs the
                          device's catalog entry to list it, when there is one.
      off [--fast]        Turn the device off (Light Off, or Light Off Fast).
      instant LEVEL       Change the device to LEVEL percent at once (Light Instant Change).
                          An on/off device turns on, or off for 0%.
      status              Ask for the device's state with the command its main group's type
                          in the catalog names, and read it as the type says: a level for a
                          dimmer, on or off for a device that's on/off only, or the name the
                          catalog gives the value. Any other device is asked with Light
                          Status Request.
      beep                Make the device beep (Beep). It's sent even when the catalog doesn't
                          list Beep for the device, with a note saying so.
      links               Read the device's ALL-Link database, with what each record's data
                          means when the device is known.
      selftest [--actuate] [--checklist]
                          Check that the device is healthy and set up as the Insteon device
                          catalog expects: that it answers and accepts the modem, that the
                          catalog describes it, that it reports the product key the
                          catalog gives, that it reports its state, that its ALL-Link
                          database reads with every checksum intact, that it and the
                          modem hold both records of each link the catalog gives it, each
                          group of a link that covers several on a check of its own,
                          that its records name only the modem and devices the modem is
                          linked to, and that no operating flag locks it or cuts it off.
                          Each check passes, warns, fails or is skipped, with what may put
                          it right. It only reads; --actuate also sends Beep when the
                          catalog lists a Beep that's sent to the device. --checklist also
                          lists the checks only a person can do, such as pressing a button
                          or cutting the device's power. The command fails when a check does.
      settings [--advanced]
                          Read the settings the Insteon device catalog describes for the
                          device: its operating flags (Get Operating Flags), its values
                          (extended Get, for each button where they're per button) and its
                          readings, grouped by section, with defaults and which can be
                          changed. --advanced also shows settings such as the powerline's
                          timing and X10.
      set NAME VALUE [--button N]
                          Change a setting, named as 'settings' shows it or by its catalog
                          name, such as rampRate. VALUE is on or off for a flag, a label such
                          as 0.5s, a number in the setting's unit such as 50%, or a byte such
                          as 0x1C. --button picks the button or group of a per-button
                          setting; it defaults to 1. The setting is read back afterward,
                          and the settings the catalog gives a way to write are read
                          before and after the write, for button 1 and the button
                          written, so any other setting it changed is printed as "Also
                          changed"; a reading or a value nothing writes changes on its
                          own, so it's left out, and one that can't be read again is
                          named. With --json, prints the setting, its values,
                          "otherSettingsOutcome" (how the comparison ended),
                          "rereadFailure", "changedSettings", each with its name, label,
                          button, before and after, and "unreadSettings".
                          A flag the catalog keeps, such as turning off the radio or the
                          powerline or requiring a checksum, is never written, and one it
                          guards as never set, such as a lock on linking from the device,
                          is only turned off, also through a value whose byte holds them.
      send CMD1 CMD2 [--extended [D1 ... D14]] [--no-checksum] [--force] [--wait SECONDS]
                          Send the device a direct message as given, for exploring, and print
                          its ACK or NAK and the messages it sends in the next SECONDS,
                          3 by default. Bytes are hexadecimal, such as 0x2E or 2E. With
                          --extended, the message is extended, with the data bytes given and
                          0x00 after; unless all 14 are given or --no-checksum is, D14 holds
                          the checksum i2CS devices require. Set Operating Flags (20) with
                          cmd2 0C, 0E, 19 or 00, which can cut a device off from the modem
                          or lock it, depending on the device, is sent only to a device the
                          identity cache knows whose catalog entry names that cmd2 for a
                          flag or command it doesn't guard; the refusal names the guarded
                          flag the entry gives the cmd2 to, if it has a label. Poke (29) is
                          never sent. Nor is a message the device's catalog entry never
                          sends, an extended message that writes a byte holding a guarded
                          flag, which only 'set' writes, or an extended Set (2E with D2
                          other than 00) to a device the catalog doesn't describe or with a
                          selector its catalog entry doesn't list, since which bits it
                          writes can't be told. Nothing forces them. A message the
                          catalog describes as destructive, which removes or overwrites
                          ALL-Link records, memory or counters, restores factory settings
                          or leaves the device unable to communicate with the modem, is
                          refused without --force, and so is one the catalog marks with an
                          effect this package doesn't know or with none. Every other
                          message is sent without it, including one the catalog doesn't
                          describe.

    'on', 'off', 'instant', 'status', 'beep', 'links', 'settings' and 'set' use the device's
    identity, from the identity cache or, for a device the cache doesn't know, an ID Request
    sent first, to look it up in the Insteon device catalog. 'on' and 'off' refuse a device
    that doesn't report its identity; 'beep' is sent anyway. What 'send' finds is worth adding
    to the catalog, marked as observed.
    """

  /// The help for `insteon scene`.
  public static let scene = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] scene GROUP on|off
           insteon [--hub HOST[:PORT] | --serial PATH] group GROUP on|off

    Sends Light On or Light Off to one of the modem's ALL-Link groups, from 0 to 254, with
    Send ALL-Link Command: the modem broadcasts it, then sends each device that responds to
    the group a cleanup message. Says how many responders the modem's ALL-Link database
    lists for the group, and which didn't acknowledge their cleanup.
    """

  /// The help for `insteon beep`.
  public static let beep = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] beep [--double]

    Makes the modem beep (Beep). --double beeps twice, which only later modem firmware does.
    """

  /// The help for `insteon modem`.
  public static let modem = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] modem send HEX [--force] [--wait SECONDS]

    Writes a serial command to the modem as given, for exploring, then prints everything the
    modem sends in the next SECONDS, 3 by default, in hexadecimal and as the package reads it.
    HEX is the command's bytes, starting with 02, such as 0277 or 02 77 01.

    A message to a device (0x62) or a group (0x61) is never written, with or without
    --force, when it's Set Operating Flags (0x20) with cmd2 0C, 0E, 19 or 00, which can cut
    a device off from the modem or lock it, depending on the device, or Poke (0x29), which
    writes a device's memory. Nor is one cut short. 'insteon device ADDRESS send' sends
    those Set Operating Flags to a device whose catalog entry names the cmd2 for a flag or
    command it doesn't guard.

    What a command does decides whether it needs --force. The modem is asked who it is (Get IM
    Info), and the Insteon device catalog's entry for it says what each command does. Commands
    that ask for state, link or act are sent, such as Get IM Info, Get First ALL-Link Record,
    Start ALL-Linking with link code 00, 01 or 03, Cancel ALL-Linking, Send X10 and Beep.
    Commands that change a setting the modem keeps need --force, and so do those that remove
    or overwrite what it keeps or stop it answering, such as Reset the IM (0x67), Start
    ALL-Linking with link code FF, Manage ALL-Link Record codes 20, 40, 41 and 80 (add, change
    or delete a record), RF Sleep (0x72) and Write Database (0x76). The Set ACK byte commands
    (0x68, 0x70 and 0x71), 0x79 and 0x7A change a setting, so they need --force. A command the
    catalog's entry doesn't describe, or any command for a modem the catalog has no entry for,
    needs --force too, except the ones the insteon command itself sends that ask for state,
    link or act: Get IM Info, Start ALL-Linking with link code 00, 01 or 03, Cancel
    ALL-Linking, reading the ALL-Link database (Get First and Get Next ALL-Link Record,
    Manage ALL-Link Record codes 00 and 01), Send ALL-Link Command and Beep. A command the
    catalog marks as never sent is never written, with or without --force.

    If the modem can't say who it is, nothing is written, with or without --force.

    Without --force, a command is also refused when the package doesn't know its number, since
    the modem's answer can't be read, and a message (0x62) that writes to a device is:
    Read/Write ALL-Link Database (0x2F), any other Set Operating Flags (0x20), or Extended
    Set/Get (0x2E) with D2 other than 00. Use 'insteon device ADDRESS set' or 'insteon device
    ADDRESS send', which check a message against the device's catalog entry, for those. A
    command must also have the length its number calls for, counting 02: 8 bytes for a
    standard message and 22 for an extended one, and 2 or 3 for Beep (0x77).

    What you find is worth adding to the Insteon device catalog, marked as observed.

      --force             Send a command that changes or erases what the modem keeps, or
                          that nothing describes, or is refused for its framing, even so.
      --wait SECONDS      How long to print the modem's replies. Defaults to 3.
    """

  /// The help for `insteon watch`.
  public static let watch = """
    Usage: insteon [--hub HOST[:PORT] | --serial PATH] watch [--raw]

    Prints what the modem hears until Control-C: devices' group commands, read as named
    events, such as a leak sensor's wet, when the Insteon device catalog knows the device,
    and other messages as they are. A device is known when an earlier command learned its
    identity, or when it reports one, such as when its SET button is pressed; the identities
    devices report are kept in the identity cache.

    Only messages sent to the modem, and group broadcasts from devices it has responder
    records for, reach it. To hear a device's buttons, link the modem as its responder
    with 'insteon link --responder' or 'insteon link ADDRESS --two-way'.

      --raw               Also print each message's bytes as the modem sent them, such as
                          0250 1A2B3C 012041 8F 01 00.
    """

  /// The help for `insteon hubs`.
  public static let hubs = """
    Usage: insteon hubs

    Lists the Hub files: the default environment file, and each NAME.env in the hubs
    directory beside it, hubs/NAME.env in $XDG_CONFIG_HOME/insteon or ~/.config/insteon. For
    each it shows the name to give '--hub', the address the file sets and a note. The default
    file is the one a command reads when it names no Hub; when INSTEON_HUB names a Hub, that
    Hub's file is the default instead.

    A file that can't be used says why: others can write to it, another user owns it, it
    isn't a regular file, it can't be read, or a line isn't NAME=VALUE. A file others can read
    is listed with a reminder to run chmod 600. It never shows a user name or a password.

    With no files, it says where it looked and how to create one, and exits with status 0.
    It needs no Hub or modem.

    Example:
      insteon --hub NAME info
    """

  /// The help for `insteon catalog`.
  public static let catalog = """
    Usage: insteon catalog
           insteon catalog update [--explain]

    The command names products and events from the Insteon device catalog. A copy ships
    next to the command; 'catalog update' keeps a newer one in
    $XDG_CACHE_HOME/insteon/catalog.json, or ~/.cache/insteon/catalog.json.

    'insteon catalog' prints the bundled copy's version, the cached copy's, or none, and
    which one is in use. The cached copy is used when it's in the format the command reads,
    the same MAJOR.MINOR as the bundled copy, and at least as new.

    'insteon catalog update' downloads the latest published catalog over HTTPS from
    https://brandtdaniels.github.io/insteon-device-catalog/v0/, when it's in the format the
    command reads and differs from the copy in use, and checks its SHA-256 before saving
    it. It needs no Hub or modem, reads no Hub settings, and sends nothing but the requests
    for the catalog. A catalog in a newer format needs a newer swift-insteon; the current
    copy stays until then. A published catalog older than the copy in use, or than the
    bundled copy, isn't downloaded, and the current copy stays.

    A published catalog that relaxes a safeguard the bundled copy keeps, such as describing a
    command's effect more loosely, isn't used either, and the current copy stays until a new
    version of this tool ships a refreshed bundle. The command prints the differences by
    kind; --explain prints every one, one per line, grouped by kind, to standard output, or
    as JSON with --json, whether or not the catalog was refused.

    Exit status: 0 when the catalog was updated or kept for another reason, 1 when it
    couldn't be fetched or checked, 3 when it was refused for relaxing safeguards, and 4 when
    the copy in use is already the published one.
    """

}
