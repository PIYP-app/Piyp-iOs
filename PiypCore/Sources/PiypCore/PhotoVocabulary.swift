/// The French words for what iOS recognises in a photo.
///
/// The Vision framework only gives English identifiers. Each line holds one of them, then the words that find
/// it. A general word such as "fleur" needs no list of flowers: iOS also gives the general identifiers.
enum PhotoVocabulary {
    /// Words by identifier. The first one is the name to show.
    static let words: [String: [String]] = {
        var words: [String: [String]] = [:]
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            words[String(parts[0])] = parts[1].split(separator: ",").map { $0.trimmingPrefix(while: \.isWhitespace) }.map(String.init)
        }
        return words
    }()

    private static let table = """
        abacus: boulier
        accordion: accordéon
        acorn: gland
        acrobat: acrobate, acrobatie
        adult: adulte
        adult_cat: chat adulte, chat
        agriculture: agriculture, champ
        aircraft: aéronef, avion
        airplane: avion
        airport: aéroport
        airshow: meeting aérien
        alley: ruelle
        alligator_crocodile: crocodile, alligator
        almond: amande
        ambulance: ambulance
        amusement_park: parc d'attractions, fête foraine, manège
        anchovy: anchois
        angelfish: poisson-ange
        animal: animal, animaux, bête
        ant: fourmi
        antipasti: antipasti
        anvil: enclume
        apartment: appartement, immeuble
        apple: pomme
        appliance: électroménager
        apricot: abricot
        apron: tablier
        aquarium: aquarium
        arachnid: arachnide, araignée
        arch: arche, arc
        archery: tir à l'arc
        arena: arène
        armchair: fauteuil
        art: art, œuvre
        arthropods: arthropode
        artichoke: artichaut
        arugula: roquette
        asparagus: asperge
        athletics: athlétisme
        atm: distributeur de billets
        atv: quad
        auditorium: auditorium, salle de spectacle
        aurora: aurore boréale, aurore
        australian_shepherd: berger australien
        automobile: voiture, automobile, auto
        avocado: avocat
        axe: hache
        baby: bébé, nourrisson
        backgammon: backgammon
        backhoe: tractopelle, pelleteuse
        backpack: sac à dos, sac
        bacon: bacon, lard
        badminton: badminton
        bag: sac
        bagel: bagel
        baked_goods: viennoiserie, boulangerie
        baklava: baklava
        balcony: balcon
        ball: balle, ballon
        ballet: ballet, danse classique
        ballet_dancer: danseuse, danseur, ballerine
        ballgames: jeu de balle
        balloon: ballon, ballon gonflable
        balloon_hotair: montgolfière
        banana: banane
        banner: banderole, bannière
        bar: bar
        barbell: haltère, musculation
        barge: péniche
        barn: grange
        barnacle: balane
        barracuda: barracuda
        barrel: tonneau, baril
        baseball: baseball
        baseball_bat: batte de baseball, batte
        baseball_hat: casquette
        basenji: basenji
        basket_container: panier, corbeille
        basketball: basket, basketball
        basset: basset
        bath: baignoire, bain
        bathrobe: peignoir
        bathroom: salle de bain, toilettes
        bathroom_faucet: robinet
        bathroom_room: salle de bain
        beach: plage
        beagle: beagle
        bean: haricot
        beanie: bonnet
        bear: ours
        bed: lit
        bedding: literie, drap, couette
        bedroom: chambre
        bee: abeille
        beef: bœuf
        beehive: ruche
        beekeeping: apiculture, apiculteur
        beer: bière
        beet: betterave
        begonia: bégonia
        bell: cloche
        bell_pepper: poivron
        belltower: clocher, beffroi
        bellydance: danse du ventre
        bench: banc
        bernese_mountain: bouvier bernois
        berry: baie, fruit rouge
        bib: bavoir
        bichon: bichon
        bicycle: vélo, bicyclette
        billboards: panneau publicitaire
        billiards: billard
        binoculars: jumelles
        bird: oiseau
        birdhouse: nichoir
        birthday_cake: gâteau d'anniversaire, anniversaire
        biryani: biryani
        biscotti: biscotti
        biscuit: biscuit
        bison: bison
        blackberry: mûre
        bleachers: gradin, tribune
        blender: mixeur, blender
        blizzard: blizzard, tempête de neige
        blocks: cube, jeu de construction
        blossom: floraison, fleur
        blue_sky: ciel bleu, ciel
        blueberry: myrtille
        boar: sanglier
        board_game: jeu de société, jeu
        boat: bateau
        boathouse: hangar à bateaux
        bobcat: lynx roux
        bodyboard: bodyboard
        bongo_drum: bongo
        bonsai: bonsaï
        book: livre
        bookshelf: bibliothèque, étagère
        boot: botte, bottine
        bottle: bouteille
        bouquet: bouquet
        bowl: bol, saladier
        bowling: bowling
        bowtie: nœud papillon
        boxing: boxe
        branch: branche
        brass_music: cuivre
        bread: pain
        breakdancing: breakdance
        brick: brique
        brick_oven: four à pain
        bride: mariée
        bridesmaid: demoiselle d'honneur
        bridge: pont
        briefcase: mallette
        broccoli: brocoli
        broom: balai
        brownie: brownie
        bruschetta: bruschetta
        bubble_tea: bubble tea
        bucket: seau
        building: bâtiment, immeuble
        bulldog: bouledogue
        bulldozer: bulldozer
        bullfighting: corrida
        bungee: saut à l'élastique
        burrito: burrito
        bus: bus, autobus, autocar
        butter: beurre
        butterfly: papillon
        cabinet: placard, armoire
        cableway: téléphérique, télécabine
        cactus: cactus
        cage: cage
        cake: gâteau
        cake_regular: gâteau
        cakestand: présentoir à gâteaux
        calculator: calculatrice
        calendar: calendrier
        caliper: pied à coulisse
        camel: chameau, dromadaire
        camera: appareil photo
        camping: camping
        candle: bougie
        candlestick: bougeoir, chandelier
        candy: bonbon
        candy_cane: sucre d'orge
        candy_other: bonbon
        canine: canidé, chien
        canoe: canoë
        cantaloupe: melon
        canyon: canyon, gorge
        caprese: salade caprese
        car: voiture, auto
        car_seat: siège auto
        caramel: caramel
        cardboard_box: carton
        carnation: œillet
        carnival: carnaval
        carousel: manège, carrousel
        carrot: carotte
        cart: chariot, charrette
        carton: carton, brique
        cashew: noix de cajou
        casino: casino
        casserole: gratin
        cassette: cassette
        castle: château
        cat: chat
        caterpillar: chenille
        cauliflower: chou-fleur
        cave: grotte, caverne
        cd: cd
        celebration: fête, célébration
        celery: céleri
        celestial_body: astre
        celestial_body_other: astre, planète
        cellar: cave
        cello: violoncelle
        centipede: mille-pattes
        cephalopod: poulpe, pieuvre, calamar
        cereal: céréale
        ceremony: cérémonie
        cetacean: cétacé
        chainsaw: tronçonneuse
        chair: chaise
        chair_other: chaise
        chairlift: télésiège, remontée mécanique
        chaise: chaise longue, transat
        chalkboard: tableau noir, ardoise
        chameleon: caméléon
        chandelier: lustre
        chart: graphique
        checkbook: chéquier
        cheerleading: pom-pom girl
        cheese: fromage
        cheesecake: cheesecake
        cheetah: guépard
        cherry: cerise
        chess: échecs
        chestnut: châtaigne, marron
        chewing_gum: chewing-gum
        chihuahua: chihuahua
        child: enfant
        chimney: cheminée
        chinchilla: chinchilla
        chives: ciboulette
        chocolate: chocolat
        chocolate_chip: pépite de chocolat, cookie
        chopsticks: baguettes
        christmas_decoration: décoration de noël, noël
        christmas_tree: sapin de noël, sapin, noël
        chrysanthemum: chrysanthème
        cigar: cigare
        cigarette: cigarette
        cilantro: coriandre
        circuit_board: circuit imprimé, carte électronique
        circus: cirque
        citrus_fruit: agrume
        cityscape: ville, paysage urbain
        clam: palourde
        clarinet: clarinette
        classroom: salle de classe, classe, école
        cliff: falaise
        cloak: cape
        clock: horloge, pendule
        clock_tower: tour de l'horloge, horloge
        closet: dressing, penderie
        clothesline: corde à linge, linge
        clothespin: pince à linge
        clothing: vêtement, habit
        cloudy: nuage, nuageux
        clover: trèfle
        clown: clown
        clownfish: poisson-clown
        cockatoo: cacatoès
        cocktail: cocktail
        coconut: noix de coco, coco
        coffee: café
        coffee_bean: grain de café
        coin: pièce de monnaie, pièce
        coleslaw: coleslaw
        collie: colley
        compass: boussole
        computer: ordinateur
        computer_keyboard: clavier
        computer_monitor: écran, moniteur
        computer_mouse: souris d'ordinateur
        computer_tower: unité centrale, ordinateur
        concert: concert
        conch: conque
        condiment: condiment, sauce
        conference: conférence, réunion
        consumer_electronics: électronique, appareil
        container: récipient
        convertible: décapotable, cabriolet
        conveyance: moyen de transport, transport
        cookie: cookie, biscuit
        cookware: ustensile de cuisine
        coral_reef: récif corallien, corail
        cord: corde, câble
        corgi: corgi
        corkscrew: tire-bouchon
        corn: maïs
        cornflower: bleuet
        cosmetic_tool: maquillage, cosmétique
        costume: déguisement, costume
        cougar: puma
        coupon: coupon
        cow: vache
        cowboy_hat: chapeau de cow-boy
        coyote_wolf: loup, coyote
        crab: crabe
        cranberry: canneberge, cranberry
        crane_construction: grue, chantier
        crate: caisse, cagette
        credit_card: carte bancaire, carte de crédit
        creek: ruisseau
        crepe: crêpe
        crib: berceau, lit de bébé
        cricket_sport: cricket
        croissant: croissant
        crosswalk: passage piéton
        crowd: foule
        cruise_ship: paquebot, croisière
        crutch: béquille
        cubicle: bureau
        cucumber: concombre
        cup: tasse, gobelet
        cupcake: cupcake
        currency: monnaie, billet, argent
        curry: curry
        curtain: rideau
        cutting_board: planche à découper
        cycling: cyclisme, vélo
        dachshund: teckel
        daffodil: jonquille
        dahlia: dahlia
        daikon: radis blanc
        daisy: marguerite, pâquerette
        dalmatian: dalmatien
        dam: barrage
        dancing: danse, danser
        dandelion: pissenlit
        dartboard: fléchettes
        dashboard: tableau de bord
        daytime: jour, journée
        decanter: carafe
        deck: terrasse
        decoration: décoration
        decorative_plant: plante d'intérieur, plante
        deejay: dj
        deer: cerf, biche, chevreuil
        desert: désert
        desk: bureau
        dessert: dessert
        diagram: schéma, diagramme
        dial: cadran
        diaper: couche
        dice: dé à jouer, dé
        dill: aneth
        dining_room: salle à manger
        dinosaur: dinosaure
        diorama: maquette, diorama
        dirt_road: chemin de terre, chemin
        disco_ball: boule à facettes
        dishwasher: lave-vaisselle
        diskette: disquette
        diving: plongée, plongeon
        doberman: doberman
        dock: quai
        document: document, papier
        dog: chien
        doll: poupée
        dolphin: dauphin
        dome: dôme, coupole
        domicile: maison, logement
        domino: domino
        donkey: âne
        donut: donut, beignet
        door: porte
        dove: colombe
        dragon_parade: danse du dragon
        dragonfly: libellule
        dressage: dressage
        drink: boisson
        drinking_glass: verre
        driveway: allée
        drone_machine: drone
        drum: tambour, batterie
        dumbbell: haltère
        dumpling: ravioli
        durian: durian
        eagle: aigle
        earmuffs: cache-oreilles
        easel: chevalet
        easter_egg: œuf de pâques, pâques
        edamame: edamame
        egg: œuf
        eggplant: aubergine
        electric_fan: ventilateur
        elephant: éléphant
        elevator: ascenseur
        elk: élan, wapiti
        embers: braise
        engine_vehicle: moteur
        entertainer: artiste
        envelope: enveloppe
        equestrian: équitation, cheval
        escalator: escalator
        eucalyptus_tree: eucalyptus
        evergreen: conifère, sapin
        extinguisher: extincteur
        eyeglasses: lunettes
        fairground: fête foraine
        falafel: falafel
        farm: ferme
        fedora: chapeau
        feline: félin
        fence: clôture, barrière
        fencing_sport: escrime
        ferns: fougère
        ferret: furet
        ferris_wheel: grande roue
        fig: figue
        figurine: figurine
        fire: feu, incendie
        firecracker: pétard
        fireplace: cheminée, feu de cheminée
        firetruck: camion de pompiers, pompier
        fireworks: feu d'artifice
        fish: poisson
        fishbowl: bocal à poisson
        fishing: pêche, pêcheur
        fishtank: aquarium
        flag: drapeau
        flagpole: mât
        flame: flamme
        flamingo: flamant rose
        flan: flan
        flashlight: lampe torche
        flipchart: tableau de conférence
        flipper: palme
        flower: fleur
        flower_arrangement: composition florale, bouquet
        flute: flûte
        folding_chair: chaise pliante
        foliage: feuillage, feuille
        fondue: fondue
        food: nourriture, plat, repas, manger
        foosball: baby-foot
        football: football américain
        footwear: chaussure
        forest: forêt, bois
        fork: fourchette
        forklift: chariot élévateur
        formula_one_car: formule 1
        fountain: fontaine
        fox: renard
        frame: cadre
        fried_chicken: poulet frit
        fried_egg: œuf au plat
        fries: frites
        frisbee: frisbee
        frog: grenouille
        frozen: gel, glace
        frozen_dessert: dessert glacé, glace
        fruit: fruit
        fruitcake: cake aux fruits
        furniture: meuble, mobilier
        gamepad: manette
        games: jeu
        garage: garage
        garden: jardin
        gargoyle: gargouille
        garlic: ail
        gas_mask: masque à gaz
        gastropod: gastéropode
        gazebo: kiosque, tonnelle
        gears: engrenage
        gecko: gecko
        gerbil: gerbille
        german_shepherd: berger allemand
        geyser: geyser
        gift: cadeau
        gift_card: carte cadeau
        gingerbread: pain d'épices
        giraffe: girafe
        glacier: glacier
        glove: gant
        glove_other: gant
        go_kart: karting, kart
        goat: chèvre
        goggles: masque de ski, lunettes de protection
        goldfish: poisson rouge
        golf: golf
        golf_ball: balle de golf
        golf_club: club de golf
        golf_course: parcours de golf, golf
        gown: robe
        graduation: remise de diplôme, diplôme
        graffiti: graffiti, tag
        grain: grain
        grand_prix: grand prix
        grape: raisin
        grapefruit: pamplemousse
        grass: herbe, pelouse, gazon
        grater: râpe
        grave: tombe, cimetière
        green_beans: haricot vert
        greenhouse: serre
        greyhound: lévrier
        grill: barbecue, grill
        grilled_chicken: poulet grillé, poulet
        groom: marié
        guacamole: guacamole
        guava: goyave
        guitar: guitare
        gull: mouette, goéland
        guppy: guppy
        gymnastics: gymnastique
        gyoza: gyoza
        habanero: piment
        ham: jambon
        hamburger: hamburger, burger
        hammer: marteau
        hammock: hamac
        hamster: hamster
        handwriting: écriture, manuscrit
        hangar: hangar
        hangglider: deltaplane
        harbour: port
        hardhat: casque de chantier
        harp: harpe
        hat: chapeau
        haze: brume, brouillard
        headgear: couvre-chef
        headphones: casque audio, écouteurs
        health_club: salle de sport
        hedgehog: hérisson
        helicopter: hélicoptère
        helmet: casque
        henna: henné
        herb: herbe aromatique
        heron: héron
        high_chair: chaise haute
        high_heel: talon haut, talon
        hiking: randonnée
        hill: colline
        hippopotamus: hippopotame
        hockey: hockey
        holly: houx
        honey: miel
        honeydew: melon
        hoodie: sweat à capuche
        hookah: chicha, narguilé
        horse: cheval, chevaux
        horseshoe: fer à cheval
        hospital: hôpital
        hotdog: hot-dog
        hound: chien de chasse
        hourglass: sablier
        house_single: maison
        houseboat: péniche
        housewares: article ménager
        hula: hula
        hummingbird: colibri
        hummus: houmous
        hunting: chasse
        hurdle: course de haies
        husky: husky
        hydrant: bouche d'incendie
        hyena: hyène
        ice: glaçon, glace
        ice_cream: crème glacée, glace
        ice_skates: patins à glace
        ice_skating: patinage, patinoire
        iceberg: iceberg
        igloo: igloo
        iguana: iguane
        illustrations: illustration, dessin
        insect: insecte
        interior_room: pièce, intérieur
        interior_shop: magasin, boutique
        irish_wolfhound: lévrier irlandais
        iron_clothing: fer à repasser
        island: île
        ivy: lierre
        jack_o_lantern: citrouille d'halloween, citrouille, halloween
        jack_russell_terrier: jack russell
        jacket: veste, blouson, manteau
        jacuzzi: jacuzzi
        jalapeno: piment
        jar: bocal, pot
        jeans: jean
        jeep: jeep
        jello: gelée
        jelly: confiture, gelée
        jellyfish: méduse
        jetski: jet-ski, scooter des mers
        jewelry: bijou, bijoux
        jigsaw: scie sauteuse
        jockey_horse: jockey
        joystick: joystick
        jug: cruche, carafe
        juggling: jonglage
        juice: jus
        juicer: presse-agrumes
        jungle: jungle
        kangaroo: kangourou
        karaoke: karaoké
        kayak: kayak
        kebab: kebab
        keg: fût de bière
        kettle: bouilloire
        keypad: clavier numérique
        kickboxing: kick-boxing
        kilt: kilt
        kimono: kimono
        kitchen: cuisine
        kitchen_countertop: plan de travail
        kitchen_faucet: robinet
        kitchen_oven: four
        kitchen_room: cuisine
        kitchen_sink: évier
        kite: cerf-volant
        kiteboarding: kitesurf
        kitten: chaton
        kiwi: kiwi
        knife: couteau
        koala: koala
        kohlrabi: chou-rave
        koi: carpe koï
        lab_coat: blouse
        ladle: louche
        ladybug: coccinelle
        lake: lac
        lamp: lampe
        lamppost: lampadaire, réverbère
        land: paysage, terre
        lantern: lanterne
        laptop: ordinateur portable, ordinateur
        laundry_machine: machine à laver, lave-linge
        lava: lave
        leash: laisse
        leek: poireau
        lemon: citron
        lemongrass: citronnelle
        lemur: lémurien
        leopard: léopard
        leotard: justaucorps
        lettuce: laitue, salade verte
        library: bibliothèque
        license_plate: plaque d'immatriculation
        lifejacket: gilet de sauvetage
        lifesaver: bouée
        light: lumière
        light_bulb: ampoule
        lighter: briquet
        lighthouse: phare
        lightning: éclair, foudre
        lily: lys
        lime: citron vert
        limousine: limousine
        lion: lion
        lionfish: poisson-lion
        liquid: liquide
        liquor: alcool
        living_room: salon, séjour
        lizard: lézard
        llama: lama
        loafer: mocassin
        lobster: homard
        lollipop: sucette
        luggage: bagage
        lychee: litchi
        lynx: lynx
        macadamia: noix de macadamia
        machine: machine
        mackerel: maquereau
        magazine: magazine, revue
        mailbox: boîte aux lettres
        malamute: malamute
        malinois: malinois
        mallet: maillet
        mammal: mammifère
        mandarine: mandarine, clémentine
        mango: mangue
        mangosteen: mangoustan
        mangrove: mangrove
        manhole: plaque d'égout
        map: carte, plan
        maple_tree: érable
        margarita: margarita
        marigold: souci
        marshmallow: guimauve, chamallow
        marsupial: marsupial
        martial_arts: arts martiaux, judo, karaté
        martini: martini
        mask: masque
        mast: mât
        mastiff: mastiff, dogue
        matches: allumette
        material: matière
        matzo: matza
        measuring_tape: mètre ruban
        meat: viande
        meatball: boulette
        medal: médaille
        media: média
        medicine: médicament
        megalith: mégalithe, menhir, dolmen
        megaphone: mégaphone
        melon: melon
        microphone: micro
        microscope: microscope
        microwave: micro-ondes
        military_uniform: uniforme militaire, uniforme, militaire
        milkshake: milkshake
        millipede: mille-pattes
        mistletoe: gui
        mitten: moufle
        moccasin: mocassin
        mojito: mojito
        mollusk: mollusque
        money: argent, monnaie
        monitor_lizard: varan
        monorail: monorail
        monument: monument
        moon: lune
        moose: élan, orignal
        mop: serpillière
        moss: mousse
        moth: papillon de nuit
        motocross: motocross
        motorcycle: moto
        motorhome: camping-car
        motorsport: sport automobile, course automobile
        mountain: montagne
        mousetrap: piège à souris
        mower: tondeuse
        muffin: muffin
        mug: mug, tasse
        museum: musée
        mushroom: champignon
        music: musique
        musical_instrument: instrument de musique, instrument
        mussel: moule
        mustard: moutarde
        naan: naan
        nachos: nachos
        nascar: nascar
        necktie: cravate
        nectarine: nectarine
        nest: nid
        newfoundland: terre-neuve
        newspaper: journal
        night_sky: ciel étoilé, nuit, étoile
        nightclub: boîte de nuit, discothèque
        nut: noix
        oak_tree: chêne
        oar: rame, pagaie
        oatmeal: porridge, flocons d'avoine
        obelisk: obélisque
        ocean: mer, océan
        office_supplies: fourniture de bureau
        omelet: omelette
        onion: oignon
        optical_equipment: instrument d'optique
        oranges: orange
        orchard: verger
        orchestra: orchestre
        orchid: orchidée
        organ_instrument: orgue
        origami: origami
        ostrich: autruche
        otter: loutre
        outdoor: extérieur, plein air
        oven: four
        owl: hibou, chouette
        oyster: huître
        pacifier: tétine
        paella: paella
        paintball: paintball
        paintbrush: pinceau
        painting: peinture, tableau
        palm_tree: palmier
        pan: poêle
        pancake: pancake
        panda: panda
        papaya: papaye
        paper_bag: sac en papier
        parachute: parachute
        parade: défilé, parade
        parakeet: perruche
        parasailing: parachute ascensionnel
        park: parc
        parking_lot: parking
        parrot: perroquet
        passionfruit: fruit de la passion
        passport: passeport
        pasta: pâtes
        pastry: pâtisserie
        path: chemin, sentier
        patio: patio, terrasse
        payphone: cabine téléphonique
        pea: petit pois
        peach: pêche
        peacock: paon
        peanut: cacahuète
        pear: poire
        pecan: noix de pécan
        pelican: pélican
        pen: stylo
        penguin: manchot, pingouin
        people: personne, gens
        pepper_veggie: poivron, piment
        pepperoni: pepperoni
        peregrine: faucon pèlerin, faucon
        performance: spectacle
        pergola: pergola
        persimmon: kaki
        petunia: pétunia
        phone: téléphone
        piano: piano
        pickle: cornichon
        pie: tarte, tourte
        pier: jetée, ponton
        pierogi: pierogi
        pig: cochon, porc
        pigeon: pigeon
        piggybank: tirelire
        pillow: oreiller, coussin
        pineapple: ananas
        ping_pong: ping-pong, tennis de table
        pipe: tuyau, pipe
        pistachio: pistache
        pita: pita
        pitbull: pitbull
        pizza: pizza
        plant: plante
        plate: assiette
        play_card: carte à jouer
        playground: aire de jeux
        pliers: pince
        plum: prune
        podium: podium
        poinsettia: poinsettia
        poker: poker
        pole: poteau
        police_car: voiture de police, police
        polka_dots: pois
        polo: polo
        pomegranate: grenade
        pomeranian: loulou de poméranie, spitz
        poncho: poncho
        poodle: caniche
        pool: piscine
        popcorn: pop-corn
        popsicle: glace à l'eau, esquimau
        porch: porche, véranda
        porcupine: porc-épic
        portal: portail
        porthole: hublot
        pot_cooking: casserole, marmite
        potato: pomme de terre, patate
        poultry: volaille, poulet
        power_saw: scie électrique
        prairie_dog: chien de prairie
        pretzel: bretzel
        printed_page: page imprimée, texte
        printer: imprimante
        propeller: hélice
        puck: palet
        pudding: pudding
        puffer_fish: poisson-globe
        puffin: macareux
        pug: carlin
        pulley: poulie
        pumpkin: citrouille, potiron, courge
        puppet: marionnette
        purse: sac à main, sac
        putt: putt
        puzzles: puzzle
        pylon: pylône
        pyramid: pyramide
        pyrotechnics: pyrotechnie
        python: python
        quesadilla: quesadilla
        quinoa: quinoa
        rabbit: lapin
        raccoon: raton laveur
        racquet: raquette
        radish: radis
        rafting: rafting
        railroad: voie ferrée, chemin de fer
        rainbow: arc-en-ciel
        rake: râteau
        rambutan: ramboutan
        ramen: ramen
        rangoli: rangoli
        raptor: rapace
        raspberry: framboise
        rat: rat
        ratchet: clé à cliquet
        rattlesnake: serpent à sonnette
        raven: corbeau
        raw_glass: verre brut
        receipt: ticket de caisse, reçu, facture
        record: vinyle, disque
        recreation: loisir
        red_envelope: enveloppe rouge
        red_wine: vin rouge, vin
        refrigerator: réfrigérateur, frigo
        reptile: reptile
        restaurant: restaurant, resto
        retriever: golden retriever, labrador
        rhinoceros: rhinocéros
        rhubarb: rhubarbe
        rice: riz
        rice_field: rizière
        rickshaw: pousse-pousse, tuk-tuk
        ridgeback: ridgeback
        rim: jante
        rink: patinoire
        risotto: risotto
        river: rivière, fleuve
        road: route
        road_other: route
        road_safety_equipment: signalisation routière
        rock_climbing: escalade
        rocket: fusée
        rocks: rocher, pierre, caillou
        rodent: rongeur
        rodeo: rodéo
        roe: œufs de poisson, caviar
        rollercoaster: montagnes russes
        rollerskates: patins à roulettes, roller
        rollerskating: roller
        rolling_pin: rouleau à pâtisserie
        roof: toit
        rope: corde
        rose: rose
        rosemary: romarin
        rotisserie: rôtisserie
        rottweiler: rottweiler
        roulette: roulette
        rowboat: barque
        rugby: rugby
        ruins: ruine
        sack: sac en toile
        saddle: selle
        safety_vest: gilet de sécurité
        sailboat: voilier, bateau à voile
        saint_bernard: saint-bernard
        salad: salade
        salami: salami, saucisson
        salmon: saumon
        samba: samba
        samosa: samoussa
        sand: sable
        sand_dune: dune
        sandal: sandale
        sandcastle: château de sable
        sandpiper: bécasseau
        sandwich: sandwich
        sangria: sangria
        santa_claus: père noël, noël
        sardine: sardine
        sari: sari
        satay: satay
        sauerkraut: choucroute
        sausage: saucisse
        saxophone: saxophone
        scallop: coquille saint-jacques
        scarab: scarabée
        scarecrow: épouvantail
        scarf: écharpe, foulard
        schnauzer: schnauzer
        scissors: ciseaux
        scone: scone
        scooter: trottinette, scooter
        scoreboard: tableau d'affichage
        scorpion: scorpion
        scrambled_eggs: œufs brouillés
        screenshot: capture d'écran
        screwdriver: tournevis
        scuba: plongée sous-marine, plongée
        seabass: bar de mer, loup de mer
        seafood: fruits de mer
        seahorse: hippocampe
        seal: phoque
        sealion: otarie
        seashell: coquillage
        seasonings: assaisonnement
        seat: siège
        seaweed: algue
        seed: graine
        seesaw: balançoire à bascule
        semi_truck: semi-remorque, camion
        sequoia: séquoia
        sesame: sésame
        setter: setter
        sewing: couture
        shark: requin
        shawarma: chawarma
        shed: cabane, abri de jardin
        sheep: mouton
        sheepdog: chien de berger
        shellfish: crustacé
        shellfish_prepared: fruits de mer
        shipyard: chantier naval
        shoes: chaussure
        shopping_cart: caddie
        shore: rivage, côte, littoral
        shower: douche
        shrub: arbuste, buisson
        sidewalk: trottoir
        sign: panneau, pancarte
        silo: silo
        singer: chanteur, chanteuse
        skateboard: skateboard, skate
        skateboarding: skateboard, skate
        skatepark: skatepark
        skating: patinage
        skeleton: squelette
        ski_boot: chaussure de ski
        ski_equipment: équipement de ski, ski
        skiing: ski, skieur
        skull: crâne
        skunk: moufette
        sky: ciel
        skydiving: chute libre, saut en parachute
        skyscraper: gratte-ciel
        sled: luge, traîneau
        sledding: luge
        slide_toy: toboggan
        smokestack: cheminée d'usine
        smoking_item: tabac
        smoothie: smoothie
        snail: escargot
        snake: serpent
        snake_other: serpent
        snapdragon: gueule-de-loup
        snapper: vivaneau
        sneaker: basket, baskets
        snorkeling: snorkeling, palmes masque et tuba
        snow: neige
        snowball: boule de neige
        snowboard: snowboard
        snowboarding: snowboard
        snowman: bonhomme de neige
        snowmobile: motoneige
        snowshoe: raquettes à neige
        soccer: football, foot
        sock: chaussette
        soda: soda, coca
        sofa: canapé, sofa
        softball: softball
        solar_panel: panneau solaire
        sombrero: sombrero
        souffle: soufflé
        soup: soupe
        souvlaki: souvlaki
        spaghetti: spaghetti
        spaniel: épagneul, cocker
        spareribs: travers de porc
        sparkler: cierge magique
        sparkling_wine: champagne, vin mousseux, vin
        sparrow: moineau
        spatula: spatule
        speakers_music: enceinte, haut-parleur
        speedboat: hors-bord
        spice: épice
        spider: araignée
        spiderweb: toile d'araignée
        spinach: épinard
        spoon: cuillère
        sport: sport
        sports_equipment: équipement de sport
        sportscar: voiture de sport
        spotlight: projecteur
        springroll: rouleau de printemps, nem
        sprinkler: arroseur
        squash_sport: squash
        squirrel: écureuil
        stadium: stade
        stained_glass: vitrail, vitraux
        stairs: escalier, marche
        starfish: étoile de mer
        starfruit: carambole
        statue: statue, sculpture
        steak: steak
        steamer_cookware: cuit-vapeur
        stereo: chaîne hi-fi
        stethoscope: stéthoscope
        sticky_note: post-it
        stingray: raie
        stir_fry: sauté de légumes, wok
        stool: tabouret
        stopwatch: chronomètre
        storefront: vitrine, devanture
        stork: cigogne
        storm: tempête
        stove: cuisinière, gazinière
        straw_drinking: paille
        straw_hay: foin, paille
        strawberry: fraise
        street: rue
        street_sign: panneau de rue, panneau
        streetcar: tramway
        stretcher: brancard
        string_instrument: instrument à cordes
        stroller: poussette
        structure: construction
        strudel: strudel
        stuffed_animals: peluche, doudou
        submarine_water: sous-marin
        sugar_cube: morceau de sucre, sucre
        suit: costume
        suitcase: valise
        sumo: sumo
        sun: soleil
        sunbathing: bronzage, bain de soleil
        sundial: cadran solaire
        sunfish: poisson-lune
        sunflower: tournesol
        sunflower_seeds: graine de tournesol
        sunglasses: lunettes de soleil, lunettes
        sunhat: chapeau de soleil, chapeau
        sunset_sunrise: coucher de soleil, lever de soleil, soleil
        surfboard: planche de surf, surf
        surfing: surf
        sushi: sushi
        suv: 4x4, suv, voiture
        swan: cygne
        swimming: natation, nager, baignade
        swimsuit: maillot de bain
        swing_playground: balançoire
        swivel_chair: chaise de bureau
        sword: épée
        swordfish: espadon
        syringe: seringue
        tabbouleh: taboulé
        table: table
        tableware: vaisselle
        tachometer: compte-tours
        taco: taco
        taffy: confiserie
        tambourine: tambourin
        tapas: tapas
        tapioca_pearls: perles de tapioca
        taro: taro
        tattoo: tatouage
        tea_drink: thé
        teapot: théière
        teen: adolescent, ado
        telescope: télescope
        television: télévision, télé
        tempura: tempura
        tennis: tennis
        tent: tente
        tequila: tequila
        teriyaki: teriyaki
        terrarium: terrarium
        terrier: terrier
        textile: tissu, textile
        theater: théâtre
        thermometer: thermomètre
        thermos: thermos
        thermostat: thermostat
        thunderstorm: orage
        tiara: diadème
        ticket: ticket, billet
        tiger: tigre
        timepiece: montre
        tiramisu: tiramisu
        tire: pneu
        toad: crapaud
        toaster: grille-pain
        toaster_oven: mini-four
        toilet_seat: toilettes, wc
        tomato: tomate
        tool: outil
        toolbox: boîte à outils
        tornado: tornade
        tortilla: tortilla
        tortoise: tortue terrestre, tortue
        toucan: toucan
        tower: tour
        toy: jouet
        track_rail: rail
        tractor: tracteur
        traffic_light: feu tricolore, feu rouge
        trail: sentier, chemin
        train: train
        train_real: train
        train_station: gare
        train_toy: petit train
        trampoline: trampoline
        tramway: tramway
        trash_can: poubelle
        treadmill: tapis de course
        tree: arbre
        tricycle: tricycle
        tripod: trépied
        trombone: trombone
        trophy: trophée, coupe
        trout: truite
        truck: camion
        trumpet: trompette
        tuba: tuba
        tulip: tulipe
        tuna: thon
        tunnel: tunnel
        turmeric: curcuma
        turntable: platine vinyle, platine
        turtle: tortue
        tuxedo: smoking
        typewriter: machine à écrire
        ukulele: ukulélé
        umbrella: parapluie, parasol
        underwater: sous l'eau, fond marin
        ungulates: ongulé
        urchin: oursin
        utensil: ustensile, couvert
        vacuum: aspirateur
        van: camionnette, van, fourgon
        vase: vase
        vegetable: légume
        vegetation: végétation, verdure
        vehicle: véhicule
        vehicle_toy: petite voiture
        videogame: jeu vidéo
        vineyard: vigne, vignoble
        violin: violon
        vizsla: braque hongrois
        volcano: volcan
        volleyball: volley, volleyball
        vulture: vautour
        waffle: gaufre
        wagon: wagon
        wakeboarding: wakeboard
        wallet: portefeuille
        walrus: morse
        warship: navire de guerre
        wasabi: wasabi
        washbasin: lavabo
        watch: montre
        water: eau
        water_body: étendue d'eau, plan d'eau
        watercraft: embarcation, bateau
        waterfall: cascade, chute d'eau
        watering_can: arrosoir
        watermelon: pastèque
        watermill: moulin à eau, moulin
        waterpolo: water-polo
        watersport: sport nautique
        waterways: canal, cours d'eau
        wedding: mariage
        wedding_cake: gâteau de mariage, pièce montée
        wedding_dress: robe de mariée
        weight_scale: balance
        weimaraner: braque de weimar
        wetland: marais, marécage
        wetsuit: combinaison de plongée
        whale: baleine
        wheat: blé
        wheel: roue
        wheelbarrow: brouette
        wheelchair: fauteuil roulant
        whisk: fouet
        white_bread: pain de mie
        white_wine: vin blanc, vin
        whiteboard: tableau blanc
        willow: saule
        winch: treuil
        wind_turbine: éolienne
        windmill: moulin à vent, moulin
        window: fenêtre
        windsurfing: planche à voile
        wine: vin
        wine_bottle: bouteille de vin, vin
        winter_sport: sport d'hiver
        wonton: wonton
        wood_natural: bois
        wood_processed: bois, planche
        woodpecker: pic-vert
        woodwind: instrument à vent
        workout: entraînement, musculation
        worm: ver de terre
        wreath: couronne
        wrench: clé anglaise
        wrestling: lutte, catch
        xylophone: xylophone
        yacht: yacht
        yarn: laine, pelote
        yoga: yoga
        yogurt: yaourt
        yolk: jaune d'œuf
        zebra: zèbre
        zoo: zoo
        zucchini: courgette
        """
}
