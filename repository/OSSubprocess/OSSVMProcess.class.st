"
OSSVMProcess represents the operating system process in which this Pharo VM is currently running. OSSVMProcess has a unique instance accessed via #vmProcess and it also uses a unique instance of  OSSUnixSystemAccessor  which provides access to the external operating system.

OSSVMProcess can answer some information about the OS process running the VM, such as running PID, children, etc etc. More can be added later. 

Another important task of this class is to keep track of all the launched children processes (instances of OSSUnixSubprocess). Whenever a process is started it's registered in OSSVMProcess and unregister in certain scenarios (see senders of #unregisterChildProcess:). We keep a  list of all our children, and ocasionally prune all those that have already been exited. 

This class takes care of running what we call the ""child watcher"" which is basically a way to monitor children status and collect exit code when they finish. This also  guarantees not to let zombies process (a child whose parent did not collected child exit status). It asks for the exit status of our children while some of them run, and does nothing otherwise. For more details, see method #initializeChildWatcher.
 
"
Class {
	#name : 'OSSVMProcess',
	#superclass : 'Object',
	#instVars : [
		'accessProtect',
		'childProcessList',
		'systemAccessor',
		'pid',
		'childListTreshold',
		'sessionID',
		'mutexForCwd',
		'sigChldSemaphore',
		'childWatcher',
		'childRegistered',
		'uncollectedChildren'
	],
	#classVars : [
		'VMProcess'
	],
	#pools : [
		'LibCErrnoSharedPool',
		'LibCWaitSharedPool'
	],
	#category : 'OSSubprocess',
	#package : 'OSSubprocess'
}

{ #category : 'initialize - release' }
OSSVMProcess class >> initialize [
	"Loading this version over one that forwarded SIGCHLD must run this again: it ends the watcher and the forwarding
	of that version. See #initializeChildWatcher for the reason"

	self initializeVMProcessInstance.
	SessionManager default registerToolClassNamed: self name
]

{ #category : 'initialize - release' }
OSSVMProcess class >> initializeVMProcessInstance [

	VMProcess ifNotNil: [
		VMProcess finalizePreviousSession.
		VMProcess := nil ].
	Smalltalk os isWindows ifFalse: [
		VMProcess := self basicNew initialize ]
]

{ #category : 'instance creation' }
OSSVMProcess class >> new [

	self error: 'Only one instance of OSSVMProcess or any of its subclasses should exist in the image. Use #vmProcess to obtain the singleton instance.'.

]

{ #category : 'system startup' }
OSSVMProcess class >> shutDown: quitting [
	self vmProcess ifNotNil: [:a | a shutDown: quitting]
]

{ #category : 'system startup' }
OSSVMProcess class >> startUp: resuming [

	resuming ifTrue: [ self initializeVMProcessInstance ]
]

{ #category : 'OS Process' }
OSSVMProcess class >> tryToDisableOSProcessSigchldHandler [
	
	self flag: #fixIt. "hack!!!!"
	Smalltalk at: #OSProcess ifPresent: [ 
		(Smalltalk at: #OSProcess) thisOSProcess processAccessor restoreSigChld. 
		(Smalltalk at: #OSProcess) thisOSProcess processAccessor grimReaperProcess terminate.
		(Smalltalk at: #ThisOSProcess) shutDown: true.
		Smalltalk removeFromShutDownList: (Smalltalk at: #ThisOSProcess).
		Smalltalk removeFromStartUpList: (Smalltalk at: #ThisOSProcess).
	].
]

{ #category : 'accessing' }
OSSVMProcess class >> vmProcess [
	"Answer a single instance representing the OS process in 
	which this Smalltalk VM and image is executing."

	^ VMProcess
]

{ #category : 'childs management' }
OSSVMProcess >> activeChildren [
	"Answer child processes which are currently believed to be running.
	The children are asked outside of the critical section, because #isRunning enters it too."

	^ (accessProtect critical: [ childProcessList copy ]) select: [ :process | process isRunning ]
]

{ #category : 'childs management' }
OSSVMProcess >> allMyChildren [

	^ childProcessList
]

{ #category : 'child watching' }
OSSVMProcess >> checkFinishedChild: aSubprocess pid: aPid [
	"Answers whether the child aPid, which aSubprocess started, has finished. If so, collects its exit status.
	Does a waitpid() with the flag WNOHANG, which answers immediately: 0 if the child still runs, its pid if it has exited.
	It asks for aPid and never for any child (-1), because the exit status can be collected only once:
	the one of a child started by other means belongs to whoever started it.

	http://man7.org/linux/man-pages/man2/waitpid.2.html"

	| statusPointer returnValue |
	statusPointer := ExternalAddress allocate: systemAccessor sizeOfInt.
	[
		returnValue := self primitiveWaitpid: aPid statusPointer: statusPointer options: WNOHANG.
		returnValue = 0 ifTrue: [ ^ false ].
		"After a second run, aSubprocess is about its new child, and nobody asks for the status of the previous one"
		(aSubprocess pid = aPid and: [ aSubprocess isComplete not ]) ifTrue: [
			aSubprocess setExitStatus: (returnValue = aPid
					ifTrue: [ statusPointer signedLongAt: 1 ]
					ifFalse: [ self unknownExitStatus ]).
			aSubprocess processHasExitNotification ] ]
			ensure: [ statusPointer free ].
	^ true
]

{ #category : 'child watching' }
OSSVMProcess >> checkFinishedChildren [
	"Collects the exit status of each child that has finished"

	(accessProtect critical: [ self uncollectedChildren copy ]) do: [ :each |
		(self checkFinishedChild: each value pid: each key) ifTrue: [
			accessProtect critical: [ self uncollectedChildren remove: each ] ] ]
]

{ #category : 'childs management' }
OSSVMProcess >> childPids [

	^ childProcessList collect: [ :process | process pid ]

]

{ #category : 'childs management' }
OSSVMProcess >> exitedChildren [
	"Answer child processes which have exited and are no longer running."

	^ accessProtect critical: [ childProcessList select: [ :process | process isComplete ]].

]

{ #category : 'library path' }
OSSVMProcess >> ffiLibraryName [ 
	^ LibC
]

{ #category : 'updating' }
OSSVMProcess >> finalizePreviousSession [
	"This method is likely called at image startup and it's job is to finalize
	stuff related to the previous run and let everything clean so that 
	the unique instance vmProcess of OSSVMProcess can be initialized correctly at startup. "

	childWatcher ifNotNil: [
		childWatcher isTerminated ifFalse: [ childWatcher terminate ].
		childWatcher := nil ].
	"Only an instance created by a version that forwarded SIGCHLD has this semaphore"
	sigChldSemaphore ifNotNil: [
		self systemAccessor restoreSigChld.
		sigChldSemaphore := nil ].
	"To understand why the #stopWaiting, first read the comment of #shutDown:.
	It could happen that when the shutDown happened, the child process was in
	the wait of #waitForExitPollingEvery:doing:. Therefore, until the next cycle
	of the loop it won't do the queryExitStatus. So we may still 	have this
	problem in image startup. So just in case we run it too in the startup code."
	self activeChildren do: [ :each | each stopWaiting ]
]

{ #category : 'childs management' }
OSSVMProcess >> includesChildPid: aPid [
	"Answers whether aPid is a registered child. Those of a previous session of the image are not."

	^ accessProtect critical: [ childProcessList anySatisfy: [ :process | process pid = aPid ] ]
]

{ #category : 'initialize - release' }
OSSVMProcess >> initialize [
	"Set my instance variables to reflect the state of the OS process in which 
	this Smalltalk virtual machine is. executing."
	Smalltalk os isWindows ifTrue: [ ^ self ]. "Cannot be initialized nor used on Windows."

	accessProtect := Semaphore forMutualExclusion.
	mutexForCwd := Semaphore forMutualExclusion.
	self initializeAllMyChildren.
	systemAccessor := OSSUnixSystemAccessor forVMProcess. 
	pid := systemAccessor getPid.
	childListTreshold := 20. "Once child list gets bigger than this number, we delete all exited processes"
	self initializeSessionID.
	childRegistered := Semaphore new.
	self initializeChildWatcher.
]

{ #category : 'initialize - release' }
OSSVMProcess >> initializeAllMyChildren [
	"Use a Dictionary if process identifiers are unique. On Windows, the
	process ID is not unique, so use an OrderedCollection instead."

	^ childProcessList := OrderedCollection new

]

{ #category : 'child watching' }
OSSVMProcess >> initializeChildWatcher [
	"This is a process which waits for the death of the child processes. It polls while a child runs,
	and otherwise waits until a child is registered.

	Do not use SIGCHLD events rather than a Delay to poll. The VM forwards a signal to a semaphore from the signal handler,
	which takes a lock that the VM also takes each time it waits for external events. When the signal comes while the VM
	holds that lock, the whole VM waits forever: no Delay ends, and no exit status is collected."

	| pollingDelay |
	pollingDelay := Delay forMilliseconds: 30.
	childWatcher ifNil: [
		childWatcher := [ [
			[ accessProtect critical: [ self uncollectedChildren isEmpty ] ] whileTrue: [ childRegistered wait ].
			self checkFinishedChildren.
			pollingDelay wait ] repeat
		] newProcess priority: Processor highIOPriority.

		childWatcher resume.
		"name selected to look reasonable in the process browser"
		childWatcher name:
			((ReadStream on: childWatcher hash asString) next: 5)
			, ': the OSSubprocess child watcher' ]
]

{ #category : 'initialize - release' }
OSSVMProcess >> initializeSessionID [
	| oldFile | 
	self flag: #fixMe. 
	"grrr I need the sessionID (first int of the SQFile). .. there is no primitive to get it. Since it is the same for all files
	lets try to grab it from a file we know there will be always there: the image file."
	oldFile := OldStandardFileStream oldFileNamed: Smalltalk image imagePath.
	sessionID := oldFile basicFileID copy first: (self systemAccessor sizeOfInt).
	oldFile close.
]

{ #category : 'cwd' }
OSSVMProcess >> lockCwdWithValue: cwdNewValue encoding: encoding during: aBlock [
	"This method is a complete hack in order to support a #cmd: option in OSSUnixSubprocess. 
	OSSUnixSubprocess relies in posix_spawn() family of functions to spwan processes in the OS,
	and these functions do not allow specifying a starting working directory for the child process. 
	However, this is sometimes needed by subprocess.
	Therefore, we propose this hack. Basically, we change the current directory of the parent process (vmProcess) 
	BEFORE launching the subprocess. When the child is launched, it inherits the working directory of the parent.
	As soon as the child was launched, we rollback and put back the original working directory in the parent. 
	Because if this, it's very much likely that aBlock represents the launching of a child process.

	mutexForCwd is needed because we may have multiple children at the same time trying to change working
	directory (not thread safe..). So with mutexForCwd we sincronize this. 	

	Forking with userInterruptPriority is useful just in case there could be other Smalltalk process 
	using another code, trying to ALSO change the working directory (very very unlikely). So at least with 
	userInterruptPriority we make sure that we a higher priority than the rest of the normal user code
	and so we minimize that problem.
	
	"

	| completed |
	cwdNewValue asFileReference exists ifFalse: [ ^ self error: 'The directory: ', cwdNewValue, ' does not exist' ]. 
	completed :=  Semaphore new. 
	[ 
		| oldCwd |
		oldCwd := self systemAccessor getcwd.
		[
			self systemAccessor chdir: cwdNewValue encoding: encoding.
			mutexForCwd critical: aBlock.
		]
		ensure: [ 
			self systemAccessor chdir: oldCwd encoding: encoding.
			completed signal.	
		]
	] forkAt: Processor userInterruptPriority.
	completed wait.
	
]

{ #category : 'accessing' }
OSSVMProcess >> pid [
	^ pid
]

{ #category : 'child watching' }
OSSVMProcess >> primitiveWaitpid: aProcessId statusPointer: statusPointer options: optionBits [
	"See: https://linux.die.net/man/2/waitpid"

	^ self ffiCall: #( int waitpid(int aProcessId, void* statusPointer, int optionBits) )
]

{ #category : 'childs management' }
OSSVMProcess >> pruneExitedChildrenAfter: size [
	"Limit the size of the child process registry. Select the last entries, and unregister
	them if they are no longer active."

	(accessProtect critical: [childProcessList allButFirst: size])
		do: [ :aProcess |
			aProcess isComplete ifTrue: [ self unregisterChildProcess: aProcess ]]

]

{ #category : 'childs management' }
OSSVMProcess >> registerChildProcess: anOSProcess [
	"Register anOSProcess, and trim the child process registry to prevent excessive
	accumulation of exited children.
	The process may have finished before this registration: its exit status stays available until #checkFinishedChildren"

	accessProtect critical: [
		self uncollectedChildren add: anOSProcess pid -> anOSProcess.
		childProcessList addFirst: anOSProcess ].
	childRegistered signal.
	self pruneExitedChildrenAfter: childListTreshold.
	^ anOSProcess
]

{ #category : 'accessing' }
OSSVMProcess >> sessionID [
	"The sessionID is something internal to the VM and it's used
	as part of the fileID structure (sqFile) of StandardFileStream. 
	We use it for some file operations"
	^ sessionID
]

{ #category : 'system startup & shutdown' }
OSSVMProcess >> shutDown: quitting [
	"If we have a process that do not stop automatically (like a tail -f) and it runs
	with #fork  (at Smalltalk level)	then that process will be continue running 
	after the image has stopped and started again. 
	If this process continues running, it may be waiting via a delay polling
	and that will throw an error since waitpid() will fail since the parent process 
	(the VM process) is NOT the parent anymore of the child process.
	And so.if the process fails, it makes the system startup to fail and we cannot
	open the image anymore. See https://github.com/marianopeck/OSSubprocess/issues/12
	So... to solve this we simply make all active childs to stop waiting so that the 
	next startup of the image has no problem. 
	
	"
	quitting ifTrue: [ self activeChildren do: [ :each | each shutDown: quitting ] ].
]

{ #category : 'accessing' }
OSSVMProcess >> systemAccessor [
	^ systemAccessor 
]

{ #category : 'child watching' }
OSSVMProcess >> uncollectedChildren [
	"Answers the children whose exit status was not collected yet, as associations from a pid to its OSSUnixSubprocess,
	which has another pid after a second run. Send this only while holding accessProtect.
	It is lazy because an update of the code keeps the live vmProcess, whose children may still run."

	^ uncollectedChildren ifNil: [
		uncollectedChildren := childProcessList
			reject: [ :child | child isComplete ]
			thenCollect: [ :child | child pid -> child ] ]
]

{ #category : 'child watching' }
OSSVMProcess >> unfinishedChildren [
	"Answers the registered children whose exit status was not collected yet.
	The child watcher of an earlier version sends this. It goes on running after this version is loaded over that one."

	^ accessProtect critical: [ childProcessList reject: [ :child | child isComplete ] ]
]

{ #category : 'child watching' }
OSSVMProcess >> unknownExitStatus [
	"The status of a child that has ended, but whose status someone else collected. The child must still complete,
	or whoever waits for it would wait forever. It is an exit with 127, what the wait of a shell answers for an unknown child."

	^ 127 << 8
]

{ #category : 'childs management' }
OSSVMProcess >> unregisterChildProcess: anOSProcess [

	"Unregister anOSProcess from the list of children"

	accessProtect critical: [childProcessList remove: anOSProcess ifAbsent: [] ].
	^ anOSProcess

]
