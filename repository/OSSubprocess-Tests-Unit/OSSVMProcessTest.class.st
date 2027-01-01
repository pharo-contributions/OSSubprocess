Class {
	#name : #OSSVMProcessTest,
	#superclass : #OSSAbstractUnixSubprocessTest,
	#category : 'OSSubprocess-Tests-Unit'
}

{ #category : #accessing }
OSSVMProcessTest >> ffiLibraryName [
	^ LibC
]

{ #category : #helpers }
OSSVMProcessTest >> primitivePclose: aStream [
	^ self ffiCall: #( int pclose ( void* aStream ) )
]

{ #category : #helpers }
OSSVMProcessTest >> primitivePopen: aCommand mode: aMode [
	^ self ffiCall: #( void* popen ( String aCommand , String aMode ) )
]

{ #category : #accessing }
OSSVMProcessTest >> runCaseManaged [
	"testChangeDirWithNonAsciiCharacters test has to download the unicode table that can take some time.
	Disable test timeout."
	^ self runCase
]

{ #category : #tests }
OSSVMProcessTest >> testChangeDir [
	| oldDir | 
	oldDir := self systemAccessor getcwd.
	OSSVMProcess vmProcess
		lockCwdWithValue: '/tmp'
		encoding: #utf8 
		during: [
			"Grrr in latest OSX /tmp is mapped to /private/tmp..."
			self assert: ((self systemAccessor getcwd = '/tmp') or: [ self systemAccessor getcwd = '/private/tmp' ]).
		].
	self assert: self systemAccessor getcwd equals: oldDir
				
]

{ #category : #tests }
OSSVMProcessTest >> testChangeDirWithNonAsciiCharacters [
	| oldDir newDir duringSystemCwd | 
	oldDir := self systemAccessor getcwd.
	newDir := FileLocator temp / 'strangË foldér namê'.
	newDir ensureCreateDirectory.

	OSSVMProcess vmProcess
		lockCwdWithValue: newDir fullName
		encoding: #utf8
		during: [ duringSystemCwd := self systemAccessor getcwd ].
	duringSystemCwd := UnicodeNormalizer new toNFC: duringSystemCwd.

	"Grrr in latest OSX /tmp is mapped to /private/tmp..."
	self assert: ((duringSystemCwd = newDir fullName) or: [ duringSystemCwd = ('/private' , newDir fullName) ]).
	self assert: self systemAccessor getcwd equals: oldDir.
	newDir ensureDelete.
]

{ #category : #tests }
OSSVMProcessTest >> testChangeDirWithNonExistingDir [
	| oldDir |
	oldDir := self systemAccessor getcwd.
	[ OSSVMProcess vmProcess
		lockCwdWithValue: '/tmpWhatever'
		encoding: #utf8
		during: [  ] ]
	on: Error
	do: [ :ex | self assert: (ex printString includesSubstring: 'does not exist') ].
	self assert: self systemAccessor getcwd equals: oldDir
]

{ #category : #tests }
OSSVMProcessTest >> testChildStartedByOtherMeansKeepsItsExitStatus [
	| command stream |
	command := self newCommand
		command: '/bin/sleep';
		arguments: #( '1' );
		run.
	stream := self primitivePopen: 'exit 3' mode: 'r'.
	command waitForExit.
	self assert: (self primitivePclose: stream) equals: 3 << 8
]

{ #category : #tests }
OSSVMProcessTest >> testChildWhoseExitStatusIsCollectedByOthersCompletes [
	| command |
	command := self newCommand
		command: '/bin/sh';
		arguments: #( '-c' 'exit 0' );
		run.
	OSSVMProcess vmProcess primitiveWaitpid: command pid statusPointer: ExternalAddress new options: 0.
	command waitForExitWithTimeout: 5 seconds.
	self assert: command isComplete.
	self deny: command isSuccess
]

{ #category : #tests }
OSSVMProcessTest >> testChildrenAreCollectedAfterUpdateOfTheCode [
	"An update keeps the live vmProcess, in which a new variable is nil"
	| commands |
	commands := #( 'sleep 1; exit 3' 'exit 4' ) collect: [ :script |
		self newCommand
			command: '/bin/sh';
			arguments: { '-c'. script };
			yourself ].
	commands first run.
	OSSVMProcess vmProcess instVarNamed: 'uncollectedChildren' put: nil.
	commands second run.
	commands do: [ :command | command waitForExitWithTimeout: 5 seconds ].
	self assert: (commands collect: [ :command | command exitStatusInterpreter exitStatus ]) equals: #( 3 4 )
]

{ #category : #tests }
OSSVMProcessTest >> testChildrenCollectionsWithOneProcessBeforeAndAfter [
	| command | 
	OSSVMProcess vmProcess initializeAllMyChildren. 
	command := self newCommand 
		command: '/bin/sleep';
		arguments: {'2'}.
	
	command run. 
	
	self assert: OSSVMProcess vmProcess allMyChildren size equals: 1.
	self assert: OSSVMProcess vmProcess allMyChildren first == command.
	self assert: OSSVMProcess vmProcess activeChildren size equals: 1.
	self assert: OSSVMProcess vmProcess activeChildren first == command.
	self assert: OSSVMProcess vmProcess exitedChildren isEmpty.
	self assert: OSSVMProcess vmProcess childPids size equals: 1.
	self assert: OSSVMProcess vmProcess childPids first equals: command pid.
	
	command waitForExit. 
	
	self assert: OSSVMProcess vmProcess allMyChildren size equals: 1.
	self assert: OSSVMProcess vmProcess allMyChildren first == command.
	self assert: OSSVMProcess vmProcess activeChildren size equals: 0.
	self assert: OSSVMProcess vmProcess exitedChildren size equals: 1.
	self assert: OSSVMProcess vmProcess exitedChildren first == command.
	self assert: OSSVMProcess vmProcess childPids size equals: 1.
	self assert: OSSVMProcess vmProcess childPids first equals: command pid.
			

]

{ #category : #tests }
OSSVMProcessTest >> testInitializeChildren [

	OSSVMProcess vmProcess initializeAllMyChildren.
	
	self assert: OSSVMProcess vmProcess allMyChildren isEmpty.
	self assert: OSSVMProcess vmProcess activeChildren isEmpty.
	self assert: OSSVMProcess vmProcess exitedChildren isEmpty.
	self assert: OSSVMProcess vmProcess childPids isEmpty.
	
	
			

]

{ #category : #tests }
OSSVMProcessTest >> testIsRunningKeepsExitStatus [
	"The exit status can be collected only once, so the question must not take it from whoever waits"
	| command |
	command := self newCommand
		command: '/bin/sh';
		arguments: #( '-c' 'sleep 1; exit 3' );
		run.
	self assert: command isRunning.
	[ command isRunning ] whileTrue.
	command waitForExitWithTimeout: 5 seconds.
	self assert: command exitStatusInterpreter exitStatus equals: 3
]

{ #category : #tests }
OSSVMProcessTest >> testIsRunningOfChildFromPreviousSession [
	"At startup, a new vmProcess replaces the previous one and has no children"
	| command |
	command := self newCommand
		command: '/bin/sleep';
		arguments: #( '1' );
		run.
	self assert: command isRunning.
	OSSVMProcess vmProcess unregisterChildProcess: command.
	self deny: command isRunning.
	self deny: command isComplete.
	command waitForExitWithTimeout: 5 seconds
]

{ #category : #tests }
OSSVMProcessTest >> testPruneExitedChildrenAfter [
	| command | 
	OSSVMProcess vmProcess initializeAllMyChildren. 
	command := self newCommand 
		command: '/bin/ls'.
	command runAndWait. 
	
	self assert: OSSVMProcess vmProcess exitedChildren size equals: 1.
	OSSVMProcess vmProcess pruneExitedChildrenAfter: 0. 
	
	self assert: OSSVMProcess vmProcess allMyChildren isEmpty.
	self assert: OSSVMProcess vmProcess activeChildren isEmpty.
	self assert: OSSVMProcess vmProcess exitedChildren isEmpty.
	self assert: OSSVMProcess vmProcess childPids isEmpty.
	
	
]

{ #category : #tests }
OSSVMProcessTest >> testRunAgainAfterExit [
	| command |
	command := self newCommand
		command: '/bin/sh';
		arguments: #( '-c' 'exit 3' );
		runAndWait.
	command
		arguments: #( '-c' 'exit 4' );
		run;
		waitForExitWithTimeout: 5 seconds.
	self assert: command exitStatusInterpreter exitStatus equals: 4.
	self assert: (self isCollected: command pid)
]

{ #category : #tests }
OSSVMProcessTest >> testRunAgainBeforeExit [
	| command firstPid |
	command := self newCommand
		command: '/bin/sh';
		arguments: #( '-c' 'exit 3' );
		run.
	firstPid := command pid.
	command
		arguments: #( '-c' 'sleep 1; exit 4' );
		run;
		waitForExitWithTimeout: 5 seconds.
	self assert: command exitStatusInterpreter exitStatus equals: 4.
	self assert: (self isCollected: firstPid).
	self assert: (self isCollected: command pid)
]

{ #category : #tests }
OSSVMProcessTest >> testSigchldIsNotForwarded [
	"See OSSVMProcess>>#initializeChildWatcher for the reason"
	self assert: (self systemAccessor primSemaIndexFor: self systemAccessor primSigChldNumber) equals: 0
]
