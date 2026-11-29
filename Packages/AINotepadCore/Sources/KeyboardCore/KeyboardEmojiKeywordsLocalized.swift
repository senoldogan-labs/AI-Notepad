import Foundation

/// Emoji keyword tables for the keyboard languages besides English and Turkish (one line per emoji: the emoji, then its
/// lowercase keywords, no spaces inside a keyword). Same layout as the tables in `KeyboardEmojiSuggestion.swift`; English
/// keywords keep working in every language. Kept small: the keyboard extension has a tight memory limit.
let keyboardEmojiKeywordsLocalized: [KeyboardLanguage: String] = [
    .german: """
😀 glücklich lächeln
😂 lustig lachen haha
😊 froh erröten
😍 verliebt schwärmen
😘 kuss küsschen
😭 weinen heulen
😢 traurig träne
😡 wütend sauer
😱 schock schreck
😴 schlafen müde
🤔 nachdenken hmm
😎 cool sonnenbrille
🥳 feiern party
🙏 bitte danke
👍 daumen gut
👎 schlecht
👏 applaus bravo
💪 stark muskel
👋 hallo tschüss
👀 schauen augen
🔥 feuer heiß
✨ funkeln zauber
❤️ liebe herz
💔 gebrochen
🎉 glückwunsch konfetti
🎂 geburtstag torte
🎁 geschenk
🎵 musik lied
🎧 kopfhörer
🎬 film kino
🎮 spiel zocken
⚽ fußball
🏆 pokal sieger
🍕 pizza
🍔 burger
🍟 pommes
🍝 nudeln spaghetti
🥗 salat
🍞 brot
🧀 käse
🥚 ei eier
🍎 apfel
🍌 banane
🍓 erdbeere
🍫 schokolade
🍦 eis eiscreme
☕ kaffee
🍵 tee
🍺 bier
🍷 wein
💧 wasser tropfen
🐶 hund
🐱 katze
🐰 hase kaninchen
🐻 bär
🐸 frosch
🐵 affe
🐔 huhn hahn
🐦 vogel
🐝 biene
🦋 schmetterling
🐢 schildkröte
🐍 schlange
🐳 wal
🌹 rose
🌸 blume blüte
🌲 baum tanne
🍀 klee glück
🌍 welt erde
☀️ sonne sonnig
🌙 mond nacht
⭐ stern
🌧️ regen
❄️ schnee kalt winter
🌈 regenbogen
🏠 haus zuhause
🚗 auto
🚆 zug bahn
✈️ flugzeug flug
🚲 fahrrad
📱 handy telefon
💻 laptop computer
📷 foto kamera
📚 bücher buch
💡 idee glühbirne
💰 geld
📅 kalender termin
✅ erledigt fertig
⚠️ warnung achtung
🔑 schlüssel
🤝 händedruck vereinbarung
🤷 keineahnung
😋 lecker
🤒 krank
😇 engel
🥶 frieren
""",
    .french: """
😀 heureux sourire
😂 drôle rire mdr
😊 content rougir
😍 amoureux adorer
😘 bisou baiser
😭 pleurer sanglot
😢 triste larme
😡 fâché colère
😱 choc peur
😴 dormir fatigué
🤔 réfléchir hmm
😎 cool lunettes
🥳 fête célébrer
🙏 merci svp
👍 bien pouce
👎 mauvais nul
👏 applaudir bravo
💪 fort muscle
👋 salut bonjour
👀 regarder yeux
🔥 feu chaud
✨ étincelle magie
❤️ amour cœur coeur
💔 brisé
🎉 félicitations
🎂 anniversaire gâteau
🎁 cadeau
🎵 musique chanson
🎧 casque
🎬 film cinéma
🎮 jeu jouer
⚽ foot football
🏆 trophée champion
🍕 pizza
🍔 hamburger
🍟 frites
🍝 pâtes spaghetti
🥗 salade
🍞 pain
🧀 fromage
🥚 œuf oeuf
🍎 pomme
🍌 banane
🍓 fraise
🍫 chocolat
🍦 glace
☕ café
🍵 thé
🍺 bière
🍷 vin
💧 eau goutte
🐶 chien
🐱 chat
🐰 lapin
🐻 ours
🐸 grenouille
🐵 singe
🐔 poule poulet
🐦 oiseau
🐝 abeille
🦋 papillon
🐢 tortue
🐍 serpent
🐳 baleine
🌹 rose
🌸 fleur
🌲 arbre sapin
🍀 trèfle chance
🌍 monde terre
☀️ soleil ensoleillé
🌙 lune nuit
⭐ étoile
🌧️ pluie
❄️ neige froid hiver
🌈 arcenciel
🏠 maison
🚗 voiture
🚆 train
✈️ avion vol
🚲 vélo
📱 téléphone portable
💻 ordinateur
📷 photo appareil
📚 livres livre
💡 idée ampoule
💰 argent
📅 calendrier rendezvous
✅ fait terminé
⚠️ attention danger
🔑 clé clef
🤝 poignée accord
🤷 sais
😋 délicieux miam
🤒 malade
😇 ange
🥶 gelé
🍉 pastèque melon
🎈 ballon
⏰ réveil alarme
🏥 hôpital
🛒 courses panier
""",
    .spanish: """
😀 feliz sonrisa
😂 gracioso risa jaja
😊 contento sonrojo
😍 enamorado encanta
😘 beso besito
😭 llorar sollozo
😢 triste lágrima
😡 enfadado enojado
😱 susto miedo
😴 dormir cansado sueño
🤔 pensar mmm
😎 guay gafas
🥳 fiesta celebrar
🙏 gracias porfa
👍 bien vale
👎 mal
👏 aplauso bravo
💪 fuerte músculo
👋 hola adiós
👀 mirar ojos
🔥 fuego caliente
✨ brillo magia
❤️ amor corazón
💔 roto
🎉 felicidades enhorabuena
🎂 cumpleaños tarta pastel
🎁 regalo
🎵 música canción
🎧 auriculares
🎬 película cine
🎮 juego videojuego
⚽ fútbol
🏆 trofeo campeón
🍕 pizza
🍔 hamburguesa
🍟 patatas papas
🍝 pasta espaguetis
🥗 ensalada
🍞 pan
🧀 queso
🥚 huevo
🍎 manzana
🍌 plátano banana
🍓 fresa
🍫 chocolate
🍦 helado
☕ café
🍵 té
🍺 cerveza
🍷 vino
💧 agua gota
🐶 perro
🐱 gato
🐰 conejo
🐻 oso
🐸 rana
🐵 mono
🐔 gallina pollo
🐦 pájaro
🐝 abeja
🦋 mariposa
🐢 tortuga
🐍 serpiente
🐳 ballena
🌹 rosa
🌸 flor
🌲 árbol pino
🍀 trébol suerte
🌍 mundo tierra
☀️ sol soleado
🌙 luna noche
⭐ estrella
🌧️ lluvia
❄️ nieve frío invierno
🌈 arcoíris
🏠 casa hogar
🚗 coche carro
🚆 tren
✈️ avión vuelo
🚲 bicicleta bici
📱 móvil teléfono
💻 ordenador portátil
📷 foto cámara
📚 libros libro
💡 idea bombilla
💰 dinero
📅 calendario cita
✅ hecho listo
⚠️ cuidado advertencia
🔑 llave
🤝 trato acuerdo
🤷 quiensabe
😋 rico delicioso
🤒 enfermo malo
😇 ángel
🥶 congelado
""",
    .italian: """
😀 felice sorriso
😂 divertente ridere ahah
😊 contento arrossire
😍 innamorato adoro
😘 bacio bacini
😭 piangere singhiozzo
😢 triste lacrima
😡 arrabbiato furioso
😱 shock paura
😴 dormire stanco sonno
🤔 pensare mmm
😎 figo occhiali
🥳 festa festeggiare
🙏 grazie prego
👍 bene approvo
👎 male
👏 applauso bravo
💪 forte muscolo
👋 ciao salve
👀 guardare occhi
🔥 fuoco caldo
✨ scintille magia
❤️ amore cuore
💔 spezzato
🎉 complimenti auguri
🎂 compleanno torta
🎁 regalo
🎵 musica canzone
🎧 cuffie
🎬 film cinema
🎮 gioco videogioco
⚽ calcio
🏆 trofeo campione
🍕 pizza
🍔 hamburger
🍟 patatine
🍝 pasta spaghetti
🥗 insalata
🍞 pane
🧀 formaggio
🥚 uovo
🍎 mela
🍌 banana
🍓 fragola
🍫 cioccolato
🍦 gelato
☕ caffè
🍵 tè
🍺 birra
🍷 vino
💧 acqua goccia
🐶 cane
🐱 gatto
🐰 coniglio
🐻 orso
🐸 rana
🐵 scimmia
🐔 gallina pollo
🐦 uccello
🐝 ape
🦋 farfalla
🐢 tartaruga
🐍 serpente
🐳 balena
🌹 rosa
🌸 fiore
🌲 albero pino
🍀 quadrifoglio fortuna
🌍 mondo terra
☀️ sole soleggiato
🌙 luna notte
⭐ stella
🌧️ pioggia
❄️ neve freddo inverno
🌈 arcobaleno
🏠 casa
🚗 auto macchina
🚆 treno
✈️ aereo volo
🚲 bicicletta bici
📱 cellulare telefono
💻 computer portatile
📷 foto fotocamera
📚 libri libro
💡 idea lampadina
💰 soldi denaro
📅 calendario appuntamento
✅ fatto finito
⚠️ attenzione avviso
🔑 chiave
🤝 accordo stretta
🤷 boh
😋 buono delizioso
🤒 malato
😇 angelo
🥶 congelato
""",
    .portuguese: """
😀 feliz sorriso
😂 engraçado rir kkk
😊 contente corar
😍 apaixonado adoro
😘 beijo beijinho
😭 chorar soluço
😢 triste lágrima
😡 zangado raiva
😱 susto medo
😴 dormir cansado sono
🤔 pensar hmm
😎 fixe óculos
🥳 festa celebrar
🙏 obrigado obrigada
👍 bom joia
👎 mau
👏 palmas aplauso
💪 forte músculo
👋 olá tchau
👀 olhar olhos
🔥 fogo quente
✨ brilho magia
❤️ amor coração
💔 partido
🎉 parabéns
🎂 aniversário bolo
🎁 presente
🎵 música canção
🎧 fones auscultadores
🎬 filme cinema
🎮 jogo videojogo
⚽ futebol
🏆 troféu campeão
🍕 pizza
🍔 hambúrguer
🍟 batatas
🍝 massa esparguete
🥗 salada
🍞 pão
🧀 queijo
🥚 ovo
🍎 maçã
🍌 banana
🍓 morango
🍫 chocolate
🍦 sorvete gelado
☕ café
🍵 chá
🍺 cerveja
🍷 vinho
💧 água gota
🐶 cão cachorro
🐱 gato
🐰 coelho
🐻 urso
🐸 sapo
🐵 macaco
🐔 galinha frango
🐦 pássaro
🐝 abelha
🦋 borboleta
🐢 tartaruga
🐍 cobra
🐳 baleia
🌹 rosa
🌸 flor
🌲 árvore pinheiro
🍀 trevo sorte
🌍 mundo terra
☀️ sol ensolarado
🌙 lua noite
⭐ estrela
🌧️ chuva
❄️ neve frio inverno
🌈 arcoíris
🏠 casa lar
🚗 carro
🚆 comboio trem
✈️ avião voo
🚲 bicicleta bike
📱 telemóvel celular
💻 computador portátil
📷 foto câmara
📚 livros livro
💡 ideia lâmpada
💰 dinheiro
📅 calendário compromisso
✅ feito pronto
⚠️ cuidado aviso
🔑 chave
🤝 acordo negócio
🤷 sei
😋 delicioso gostoso
🤒 doente
😇 anjo
🥶 congelado
""",
    .dutch: """
😀 blij glimlach
😂 grappig lachen haha
😊 tevreden blozen
😍 verliefd dol
😘 kus kusje
😭 huilen snikken
😢 verdrietig traan
😡 boos kwaad
😱 schrik schok
😴 slapen moe
🤔 denken hmm
😎 cool zonnebril
🥳 feest vieren
🙏 alsjeblieft dankjewel
👍 goed duim
👎 slecht
👏 applaus bravo
💪 sterk spier
👋 hallo doei
👀 kijken ogen
🔥 vuur heet
✨ glitter magie
❤️ liefde hart
💔 gebroken
🎉 gefeliciteerd hoera
🎂 verjaardag taart
🎁 cadeau
🎵 muziek liedje
🎧 koptelefoon
🎬 film bioscoop
🎮 spel gamen
⚽ voetbal
🏆 trofee kampioen
🍕 pizza
🍔 hamburger
🍟 friet patat
🍝 pasta spaghetti
🥗 salade
🍞 brood
🧀 kaas
🥚 ei eieren
🍎 appel
🍌 banaan
🍓 aardbei
🍫 chocolade
🍦 ijs
☕ koffie
🍵 thee
🍺 bier
🍷 wijn
💧 water druppel
🐶 hond
🐱 kat poes
🐰 konijn
🐻 beer
🐸 kikker
🐵 aap
🐔 kip
🐦 vogel
🐝 bij
🦋 vlinder
🐢 schildpad
🐍 slang
🐳 walvis
🌹 roos
🌸 bloem
🌲 boom den
🍀 klaver geluk
🌍 wereld aarde
☀️ zon zonnig
🌙 maan nacht
⭐ ster
🌧️ regen
❄️ sneeuw koud winter
🌈 regenboog
🏠 huis thuis
🚗 auto
🚆 trein
✈️ vliegtuig vlucht
🚲 fiets
📱 telefoon mobiel
💻 laptop computer
📷 foto camera
📚 boeken boek
💡 idee gloeilamp
💰 geld
📅 agenda afspraak
✅ klaar gedaan
⚠️ waarschuwing let
🔑 sleutel
🤝 overeenkomst deal
🤷 geenidee
😋 lekker
🤒 ziek
😇 engel
🥶 bevroren
🍉 watermeloen meloen
🎈 ballon
⏰ wekker alarm
🏥 ziekenhuis
🛒 boodschappen winkelwagen
""",
    .swedish: """
😀 glad leende
😂 rolig skratta haha
😊 nöjd rodna
😍 förälskad älskar
😘 puss kyss
😭 gråta
😢 ledsen tår
😡 arg sur
😱 chock rädd
😴 sova trött
🤔 fundera hmm
😎 cool solglasögon
🥳 fest fira
🙏 snälla tack
👍 bra tumme
👎 dålig
👏 applåd bravo
💪 stark muskel
👋 hej hejdå
👀 titta ögon
🔥 eld het
✨ glitter magi
❤️ kärlek hjärta
💔 krossat
🎉 grattis
🎂 födelsedag tårta
🎁 present
🎵 musik låt
🎧 hörlurar
🎬 film bio
🎮 spel spela
⚽ fotboll
🏆 pokal mästare
🍕 pizza
🍔 hamburgare
🍟 pommes
🍝 pasta spaghetti
🥗 sallad
🍞 bröd
🧀 ost
🥚 ägg
🍎 äpple
🍌 banan
🍓 jordgubbe
🍫 choklad
🍦 glass
☕ kaffe
🍵 te
🍺 öl
🍷 vin
💧 vatten droppe
🐶 hund
🐱 katt
🐰 kanin
🐻 björn
🐸 groda
🐵 apa
🐔 kyckling höna
🐦 fågel
🐝 bi
🦋 fjäril
🐢 sköldpadda
🐍 orm
🐳 val
🌹 ros
🌸 blomma
🌲 träd gran
🍀 klöver tur
🌍 värld jorden
☀️ sol solig
🌙 måne natt
⭐ stjärna
🌧️ regn
❄️ snö kallt vinter
🌈 regnbåge
🏠 hus hem
🚗 bil
🚆 tåg
✈️ flygplan flyg
🚲 cykel
📱 mobil telefon
💻 dator bärbar
📷 foto kamera
📚 böcker bok
💡 idé glödlampa
💰 pengar
📅 kalender möte
✅ klart färdigt
⚠️ varning obs
🔑 nyckel
🤝 överenskommelse deal
🤷 vetinte
😋 gott läckert
🤒 sjuk
😇 ängel
🥶 frysa
🍉 vattenmelon melon
🎈 ballong
⏰ väckarklocka alarm
🏥 sjukhus
🛒 shopping varukorg
""",
    .finnish: """
😀 iloinen hymy
😂 hauska nauraa haha
😊 tyytyväinen punastua
😍 ihastunut ihana
😘 suukko pusu
😭 itkeä
😢 surullinen kyynel
😡 vihainen
😱 sokki pelko
😴 nukkua väsynyt
🤔 miettiä hmm
😎 siisti aurinkolasit
🥳 juhlat juhlia
🙏 kiitos ole
👍 hyvä peukku
👎 huono
👏 aplodit bravo
💪 vahva lihas
👋 moi heippa
👀 katsoa silmät
🔥 tuli kuuma
✨ kimallus taika
❤️ rakkaus sydän
💔 särkynyt
🎉 onnittelut
🎂 syntymäpäivä kakku
🎁 lahja
🎵 musiikki laulu
🎧 kuulokkeet
🎬 elokuva
🎮 peli pelata
⚽ jalkapallo
🏆 pokaali mestari
🍕 pizza
🍔 hampurilainen
🍟 ranskalaiset
🍝 pasta spagetti
🥗 salaatti
🍞 leipä
🧀 juusto
🥚 muna
🍎 omena
🍌 banaani
🍓 mansikka
🍫 suklaa
🍦 jäätelö
☕ kahvi
🍵 tee
🍺 olut
🍷 viini
💧 vesi pisara
🐶 koira
🐱 kissa
🐰 kani
🐻 karhu
🐸 sammakko
🐵 apina
🐔 kana
🐦 lintu
🐝 mehiläinen
🦋 perhonen
🐢 kilpikonna
🐍 käärme
🐳 valas
🌹 ruusu
🌸 kukka
🌲 puu kuusi
🍀 apila onni
🌍 maailma maa
☀️ aurinko aurinkoinen
🌙 kuu yö
⭐ tähti
🌧️ sade
❄️ lumi kylmä talvi
🌈 sateenkaari
🏠 koti talo
🚗 auto
🚆 juna
✈️ lentokone lento
🚲 pyörä
📱 puhelin kännykkä
💻 tietokone kannettava
📷 kuva kamera
📚 kirjat kirja
💡 idea lamppu
💰 raha rahaa
📅 kalenteri tapaaminen
✅ valmis tehty
⚠️ varoitus huom
🔑 avain
🤝 sopimus diili
🤷 enties
😋 herkullinen maukas
🤒 sairas
😇 enkeli
🥶 jäätynyt
🍉 vesimeloni melooni
🎈 ilmapallo
⏰ herätyskello hälytys
🏥 sairaala
🛒 ostokset ostoskori
""",
    .norwegian: """
😀 glad smil
😂 morsom le haha
😊 fornøyd rødme
😍 forelsket elsker
😘 kyss
😭 gråte
😢 trist tåre
😡 sint rasende
😱 sjokk redd
😴 sove trøtt
🤔 tenke hmm
😎 kul solbriller
🥳 fest feire
🙏 vennligst takk
👍 bra tommel
👎 dårlig
👏 applaus bravo
💪 sterk muskel
👋 hei hade
👀 se øyne
🔥 ild varm
✨ glitter magi
❤️ kjærlighet hjerte
💔 knust
🎉 gratulerer
🎂 bursdag kake
🎁 gave presang
🎵 musikk sang
🎧 hodetelefoner
🎬 film kino
🎮 spill spille
⚽ fotball
🏆 pokal mester
🍕 pizza
🍔 hamburger
🍟 pommes
🍝 pasta spaghetti
🥗 salat
🍞 brød
🧀 ost
🥚 egg
🍎 eple
🍌 banan
🍓 jordbær
🍫 sjokolade
🍦 iskrem is
☕ kaffe
🍵 te
🍺 øl
🍷 vin
💧 vann dråpe
🐶 hund
🐱 katt
🐰 kanin
🐻 bjørn
🐸 frosk
🐵 ape
🐔 kylling høne
🐦 fugl
🐝 bie
🦋 sommerfugl
🐢 skilpadde
🐍 slange
🐳 hval
🌹 rose
🌸 blomst
🌲 tre gran
🍀 kløver hell
🌍 verden jorden
☀️ sol solrik
🌙 måne natt
⭐ stjerne
🌧️ regn
❄️ snø kaldt vinter
🌈 regnbue
🏠 hus hjem
🚗 bil
🚆 tog
✈️ fly flyvning
🚲 sykkel
📱 mobil telefon
💻 datamaskin bærbar
📷 bilde kamera
📚 bøker bok
💡 idé lyspære
💰 penger
📅 kalender møte
✅ ferdig gjort
⚠️ advarsel obs
🔑 nøkkel
🤝 avtale deal
🤷 vetikke
😋 godt deilig
🤒 syk
😇 engel
🥶 frysende
🍉 vannmelon melon
🎈 ballong
⏰ vekkerklokke alarm
🏥 sykehus
🛒 shopping handlekurv
""",
    .danish: """
😀 glad smil
😂 sjov grine haha
😊 tilfreds rødme
😍 forelsket elsker
😘 kys
😭 græde
😢 ked tåre
😡 vred sur
😱 chok bange
😴 sove træt
🤔 tænke hmm
😎 cool solbriller
🥳 fest fejre
🙏 venligst tak
👍 godt tommel
👎 dårlig
👏 bifald bravo
💪 stærk muskel
👋 hej farvel
👀 se øjne
🔥 ild varm
✨ glimmer magi
❤️ kærlighed hjerte
💔 knust
🎉 tillykke
🎂 fødselsdag kage
🎁 gave
🎵 musik sang
🎧 hovedtelefoner
🎬 film biograf
🎮 spil spille
⚽ fodbold
🏆 pokal mester
🍕 pizza
🍔 hamburger
🍟 pommes
🍝 pasta spaghetti
🥗 salat
🍞 brød
🧀 ost
🥚 æg
🍎 æble
🍌 banan
🍓 jordbær
🍫 chokolade
🍦 is
☕ kaffe
🍵 te
🍺 øl
🍷 vin
💧 vand dråbe
🐶 hund
🐱 kat
🐰 kanin
🐻 bjørn
🐸 frø
🐵 abe
🐔 kylling høne
🐦 fugl
🐝 bi
🦋 sommerfugl
🐢 skildpadde
🐍 slange
🐳 hval
🌹 rose
🌸 blomst
🌲 træ gran
🍀 kløver held
🌍 verden jorden
☀️ sol solrig
🌙 måne nat
⭐ stjerne
🌧️ regn
❄️ sne koldt vinter
🌈 regnbue
🏠 hus hjem
🚗 bil
🚆 tog
✈️ fly flyvning
🚲 cykel
📱 mobil telefon
💻 computer bærbar
📷 foto kamera
📚 bøger bog
💡 idé pære
💰 penge
📅 kalender møde
✅ færdig gjort
⚠️ advarsel obs
🔑 nøgle
🤝 aftale deal
🤷 vedikke
😋 lækker dejlig
🤒 syg
😇 engel
🥶 frysende
🍉 vandmelon melon
🎈 ballon
⏰ vækkeur alarm
🏥 hospital sygehus
🛒 shopping indkøbskurv
""",
]
