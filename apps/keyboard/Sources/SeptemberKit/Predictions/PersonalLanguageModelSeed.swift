import Foundation

/// Built-in spoken-English background prior for `PersonalLanguageModel`.
///
/// Loaded into the in-memory `seed` layer only and never written to
/// `keyboard.sqlite`. Combines everyday spoken and assistive sentences (giving
/// natural order-5 transitions on cold start) with high-frequency spoken
/// English vocabulary for prefix completion fallback.
enum PersonalLanguageModelSeed {
    static let sentences: [String] = [
        "I would like some water please.",
        "I would like a cup of tea please.",
        "I would like coffee now.",
        "I would like to sit up for a while.",
        "I would like to rest for a few minutes.",
        "Could I have a sip of water please?",
        "Could I have a few minutes to finish typing?",
        "Could you help me get more comfortable?",
        "Could you please repeat that?",
        "Can you please wait one moment?",
        "Can you help me with this?",
        "Can you call me when you are free?",
        "Can you send me the details?",
        "Can we talk about this later?",
        "Can we meet tomorrow morning?",
        "Good morning, how are you today?",
        "Good afternoon, hope your day is going well.",
        "Good evening, how was your day?",
        "Good night, see you tomorrow.",
        "I am doing well, thank you for asking.",
        "Thank you so much for your help.",
        "Thanks for letting me know.",
        "Please give me a moment to finish writing.",
        "One second, I am still typing my reply.",
        "Please speak a little more slowly.",
        "Let me check and get back to you soon.",
        "Let me know if that works for you.",
        "Sounds good, see you this evening.",
        "Sounds great, let us do that.",
        "That makes sense to me.",
        "I agree with that approach.",
        "I think this will help us move forward quickly.",
        "We should check the next steps before starting.",
        "Do you have a few minutes to chat?",
        "What time works best for you?",
        "Where should we meet today?",
        "When are you planning to arrive?",
        "How long will it take to finish?",
        "Why did that happen earlier?",
        "I need to take a short break right now.",
        "I need my glasses cleaned please.",
        "Please adjust the pillow behind my back.",
        "Please move the screen a little closer.",
        "Please turn down the volume a little.",
        "Please turn on the light in this room.",
        "I am feeling a bit tired today.",
        "I am feeling much better now.",
        "I am ready to go whenever you are.",
        "I want to go outside for some fresh air.",
        "The weather looks really nice outside today.",
        "Did you have your lunch yet?",
        "Would you like a cup of tea or coffee?",
        "We need milk, bread, eggs, and fresh vegetables.",
        "Don't forget to check the schedule for tomorrow.",
        "I will be ready in ten minutes.",
        "I'll send you a message once I reach.",
        "I'm not sure about that yet.",
        "It's working properly now.",
        "Everything looks good on my side.",
        "Please review the changes when you get a chance.",
        "Can you check why the build failed?",
        "Let's run the tests one more time.",
        "Show me the summary before we proceed.",
        "Tell me more about what you have in mind.",
        "I really appreciate your patience and support.",
        "Have a wonderful rest of your day.",
        "See you later this week.",
        "Talk to you soon.",
    ]

    /// High-frequency everyday spoken English words ordered by frequency rank.
    static let frequentWords: String = """
    you i the to a it and that of is in what we me this he for my on have your do was no not be \
    are know can with but all so just there here they like get she go if right out about up at \
    him now one come well her how will got want think as see did good who why from let his yes \
    when going time an okay back look us would them where were take then had or been our tell \
    really some say hey could need something has too more way down make very never only people \
    over because little please love should mean said sorry give off am thank any two even much \
    doing sure thing these help first into anything still find life nothing day work their again \
    maybe must before other wait stop call after talk away than thought home night put great \
    those last better everything told new things always keep long years leave does money around \
    name place ever feel father made old which big lot done hello nice believe someone fine \
    thanks wanted kind coming house every through being course stay left enough happened came \
    may mother wrong world bad might three today listen another understand hear remember ask own \
    same show else talking found next getting care car looking son try woman went hi many mind \
    friend best mom morning trying together yourself job saw family real without room already \
    move most seen live miss actually both heard once ready head called used idea knew hold \
    happy door such brother also pretty bit took yet whole start use while since wife days guess \
    tomorrow matter meet bring tonight everyone run hard alone myself school gone end saying \
    phone play looks problem few friends ago open anyone hope face until lost excuse turn \
    business case wants says true heart soon each worry later year watch music hand having \
    probably beautiful doctor sit eat thinking young second working water person part kids late \
    stuff exactly under minute pay forget everybody change gave happen five drink far knows \
    whatever eyes taking easy times check hands minutes deal different means point inside makes \
    asked somebody mine making body afraid sleep chance dear quite four anyway close party fun \
    against word comes important set shall story number daughter least waiting hurt wish moment \
    week husband rest married game nobody children side stand read though cut started sister \
    supposed between child goes hours speak women behind almost truth able anymore playing gets \
    reason trouble break city walk town trust met office question brought yours welcome high \
    couple half cool free either seems power bye buy telling tried front team answer line send \
    news bed hurry full months save sometimes become along food outside light needs dog country \
    clear order fact six hot funny alive pick feeling living cause ahead lose plan dinner sort \
    leaving running alright promise taken safe book sent white hour anybody small perfect lives \
    special parents himself perhaps sounds serious sick company scared poor red past earth \
    possible touch sound top cannot asking win glad control human drive hair luck happens air \
    ten finally fast cold seem words hospital street hang dance meeting till others catch follow \
    sense evening known dream write million voice sweet rather felt sign lucky somewhere longer \
    calling worked quiet looked less pull careful coffee return secret weeks date seeing fall \
    given fault straight takes song future loved changed road calm wonderful turned drop learn \
    step absolutely early explain clean piece yesterday throw picture land feet wonder questions \
    speaking worth giving eye quick moving figure state strong amazing ones works act needed \
    weird worried report goodbye missing choice happening wedding strange general pain decided \
    pass tired class kept wake worse busy mistake court building finish during age ship caught \
    meant sell dark watching system suppose movie ride completely mouth totally birthday forgive \
    born imagine information instead definitely security certainly film month unless train seven \
    wear clothes hotel christmas round expect sing terrible bag history blue near broke station \
    seriously forever except thinks message entire table talked across lovely handle middle paid \
    protect using floor ran spend situation ring anywhere bill lead bought finished fair sun \
    letter simple interesting space test box group single sitting join peace forgot force short \
    normal present enjoy ground count area charge lunch miles radio ball surprise paper key boat \
    quickly gold bar fish wearing accident eight fell cover certain interested deep star sea \
    agree problems major stick offer difficult smart personal record stopped hide whether bank \
    trip relax public list afternoon brain fix proud tea service forward park standing saved \
    respect ice mess tough feels sad share camera within card fly laugh smell broken honest \
    often starting calls spent third english visit window hungry relationship moved prove \
    private wall seat position realize especially machine walking art college involved became \
    lived obviously neither accept teacher carry teach apartment upset green liked cute contact \
    joke huge store likes lawyer doubt continue appreciate cat shop driving congratulations \
    wrote village quit field decision south sleeping slow island glass beginning cash hundred \
    whose difference plane push eating north tree gift truck putting board grab stuck support \
    rules partner reach wind immediately seconds thousand gives experience cheers computer \
    promised bus search staying dreams holding suddenly usually lots shoes jump knock grow \
    river aunt patient kitchen passed final summer listening escape everywhere moon arms turns \
    address match grand nervous choose themselves decide drinking press bother foot type \
    mission named picked race risk books further action allowed orders learned price arrived \
    otherwise pictures fit favor played notice awesome smile director guard begin spot \
    surprised herself feelings ourselves dollars allow nine department apart earlier duty suit \
    bell west legs stage bunch according chicken bigger low helping admit closed names upstairs \
    arm twice cross ways indeed gas keeping energy waste helped favorite taste locked places \
    writing brothers starts form sold mention build throat figured track lock leg above \
    breakfast engine written complete video however pressure fresh sky study reading crowd \
    treat roll double cost empty level memory itself acting interest nose plans following \
    bathroom built closer band apparently excited animals flight nature raise client neck warm \
    extra bottle heavy simply animal showed keeps medical hoping bird flowers famous asleep \
    driver keys rain large local deserve stone consider weekend wondering plenty willing \
    excellent beach opportunity common bottom cook walked papers hall main necessary although \
    lights flying knowing clearly hat agreed corner code note due correct apologize language \
    stars faster cars folks several grandma shows leader leaves restaurant east cup tight \
    conversation tells pulled speed stories health advice held beyond rule hardly possibly \
    cousin emergency somehow hearing states account spoke file understood milk powerful \
    practice manager vote national career super taught biggest plays natural copy plus cake \
    freedom among breath operation crew challenge market towards bringing dropped student \
    strength size breathe color loud photo nearly sight greatest games bridge coach planning \
    checked breaking noticed fantastic serve ideas center older pack project training example \
    prepared science travel incredible grandpa paying character truly honestly survive target \
    feed nurse records breathing numbers oil belong forgotten remain original onto concerned \
    credit invited discuss research easier view chair hurts fill condition mountain turning \
    brown recognize audience society finding shirt comfortable meaning guest pieces dry \
    letting began release cards ended prepare opinion movies wash program heat usual ticket \
    prefer aware surely base matters lift lab command proof cream create afford sunday total \
    created realized noise social brilliant opened focus draw purpose letters opening lately \
    stayed falling season ends suggest joy distance responsibility whenever issue thousands \
    process shower weak tiny desk pool property settle weight pillow blanket wheelchair \
    medicine appointment caregiver schedule merge branch commit deploy snapshot keyboard \
    don't can't won't didn't isn't aren't wasn't weren't couldn't wouldn't shouldn't haven't \
    hasn't i'm i'll i've i'd you're we're they're it's that's there's let's
    """
}
