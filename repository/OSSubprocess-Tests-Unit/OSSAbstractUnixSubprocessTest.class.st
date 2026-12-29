Class {
	#name : #OSSAbstractUnixSubprocessTest,
	#superclass : #TestCase,
	#category : 'OSSubprocess-Tests-Unit'
}

{ #category : #helpers }
OSSAbstractUnixSubprocessTest >> commandClass [
	^ OSSUnixSubprocess 
]

{ #category : #helpers }
OSSAbstractUnixSubprocessTest >> isCollected: aPid [
	"Answers whether aPid is not a child of the vmProcess any more, not even a zombie"

	^ (OSSVMProcess vmProcess primitiveWaitpid: aPid statusPointer: ExternalAddress new options: 1 "WNOHANG") = -1
]

{ #category : #'instance creation' }
OSSAbstractUnixSubprocessTest >> newCommand [
	
	^ self commandClass new
]

{ #category : #private }
OSSAbstractUnixSubprocessTest >> systemAccessor [
	^ OSSVMProcess vmProcess systemAccessor
]
