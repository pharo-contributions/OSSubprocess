Class {
	#name : #OSSConcurrentProcessesTest,
	#superclass : #OSSAbstractUnixSubprocessTest,
	#category : 'OSSubprocess-Tests-Stress'
}

{ #category : #helpers }
OSSConcurrentProcessesTest >> isCollected: aCommand [
	"Answers whether aCommand is not a child of the vmProcess any more, not even a zombie"

	^ (OSSVMProcess vmProcess primitiveWaitpid: aCommand pid statusPointer: ExternalAddress new options: 1 "WNOHANG") = -1
]

{ #category : #tests }
OSSConcurrentProcessesTest >> launchAndWaitForProcessesToFinish: numberOfProcesses [

	"We set the sunit test timeout to 2 times the sleep duration.
	Otherwise default sunit test timeout is 1 minute."
	
	| processes |
	"We set the sunit test timeout to 1 second per process.
	Except for short running processes, where we keep the default timeout.
	This is for Pharo version >= 6.0"
	(self respondsTo: #timeLimit:) ifTrue: [ 
		self timeLimit: (numberOfProcesses seconds max: self defaultTimeLimit).
	].

	
	processes := (1 to: numberOfProcesses) collect: [ :index |
		self newCommand
			command: '/bin/sleep';
			arguments: { '1s' };
			yourself ].
	
	processes do: #run.
	
	processes do: [ :command | command waitForExitWithTimeout: 5 seconds ]

]

{ #category : #tests }
OSSConcurrentProcessesTest >> test100ProcessEventuallyFinishes [

	self launchAndWaitForProcessesToFinish: 100
]

{ #category : #tests }
OSSConcurrentProcessesTest >> test10ProcessEventuallyFinishes [

	self launchAndWaitForProcessesToFinish: 10
]

{ #category : #tests }
OSSConcurrentProcessesTest >> test1ProcessEventuallyFinishes [

	self launchAndWaitForProcessesToFinish: 1
]

{ #category : #tests }
OSSConcurrentProcessesTest >> testManyShortProcessesWhileVMPollsForEvents [
	"The VM polls for external events when it is idle. Here it does so all the time, so children often exit meanwhile."

	| commands poller ended |
	self timeLimit: 2 minutes.
	commands := (1 to: 2000) collect: [ :index |
		self newCommand
			command: '/bin/sh';
			arguments: { '-c'. 'exit ' , (index \\ 256) printString };
			yourself ].
	ended := Semaphore new.
	poller := [ [ ProcessorScheduler relinquishProcessorForMicroseconds: 0 ] repeat ] forkAt: Processor userBackgroundPriority.
	[
		1 to: 8 do: [ :first |
			[ [ first to: commands size by: 8 do: [ :index | (commands at: index) runAndWait ] ] ensure: [ ended signal ] ] fork ].
		8 timesRepeat: [ ended wait ] ] ensure: [ poller terminate ].
	commands withIndexDo: [ :command :index |
		self assert: command exitStatusInterpreter exitStatus equals: index \\ 256.
		self assert: (self isCollected: command) ]
]
